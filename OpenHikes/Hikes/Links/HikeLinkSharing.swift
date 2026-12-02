//
//  HikeLinkSharing.swift
//  OpenHikes
//
//  The writes behind *Share Link* and *Stop Sharing Link*, and their order:
//  one per launch, so every screen of a hike shares the same queue.
//
//  ## Making a link
//
//  1. The document is built off the main actor (``HikeLinkDocument``).
//  2. A confirmed link holding those very bytes is handed out again, once
//     the server says its record is still there. A link stopped on another
//     device, or taken down by a reviewer, is not: its row goes, and a new
//     link is made.
//  3. Otherwise a new row is written, unconfirmed, and the store saved,
//     before anything goes out (``HikeShareLink``).
//  4. The record is saved, and the row confirmed.
//  5. A save that fails is withdrawn at once where the network allows, and
//     its row let go once the record is gone.
//
//  ## Stopping
//
//  Every record the hike's rows name is deleted, and a row goes once its
//  record is gone *and* nothing can bring it back: a confirmed link, or one
//  whose save has finished. A row another device wrote and may still be
//  saving is kept, though its record was deleted now, because the save can
//  land after the delete, and a record nothing names could never be stopped.
//  It goes at a later stop, once ``settleSeconds`` have passed.
//
//  ## In turn
//
//  A hike's shares and stops run one after another, each waiting for the
//  one before it, wherever they were asked from. Leaving a hike's screen
//  leaves its save running, and a stop asked for from the screen opened
//  after would otherwise delete a record before its save landed and then
//  let its name go. The *Share* tile turns while a hike has one waiting or
//  running (``isBusy(_:)``).
//

import Foundation
import OpenHikesData
import os
import SwiftData

@Observable
final class HikeLinkSharing {
    /// How long after its row was written a save that another device sent
    /// may still land: the save's own time limit
    /// (``CloudKitHikeLinkTransport/publishTimeout``), and margin for a
    /// request the server took in just before it.
    static let settleSeconds: TimeInterval = 600

    /// The hikes with a share or stop running or waiting.
    private(set) var busy: Set<UUID> = []

    @ObservationIgnored let publisher: any HikeLinkPublishing
    @ObservationIgnored private let save: @MainActor (ModelContext) throws -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    /// The last operation queued for each hike, which the next one waits on.
    @ObservationIgnored private var tails: [UUID: Task<Void, Never>] = [:]
    /// How many operations each hike has running or waiting.
    @ObservationIgnored private var queued: [UUID: Int] = [:]
    /// Links whose save finished in this launch, landed or not: nothing of
    /// this device's can bring one back, so a stop may let it go.
    @ObservationIgnored private var settled: Set<String> = []

    static let logger = Logger(subsystem: "OpenHikes", category: "HikeLinks")

    init(
        publisher: any HikeLinkPublishing,
        save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() },
        now: @escaping @MainActor () -> Date = Date.init
    ) {
        self.publisher = publisher
        self.save = save
        self.now = now
    }

    /// Whether `hikeID` has a share or stop running or waiting.
    func isBusy(_ hikeID: UUID) -> Bool { busy.contains(hikeID) }

    /// How many operations `hikeID` has running or waiting.
    func operations(for hikeID: UUID) -> Int { queued[hikeID] ?? 0 }

    // MARK: Making a link

    /// The id of a link to `source`, the document of `hike`: the one it
    /// already has, or a new one saved.
    func share(_ hike: Hike, source: HikeLinkDocument.Source) async -> Result<String, HikeLinkFailure> {
        let hikeID = hike.id
        return await inTurn(for: hikeID) { [self] in
            do throws(HikeLinkFailure) {
                let made = try await Self.document(from: source)
                guard hike.isAttached, let context = hike.modelContext else { throw .unavailable }
                if let existing = try await liveLink(holding: made.digest, of: hikeID, in: context) {
                    return .success(existing)
                }
                return .success(try await publishNew(made, of: hikeID, in: context))
            } catch {
                return .failure(error)
            }
        }
    }

    /// The newest confirmed link of `hikeID` holding `digest` whose record
    /// is still there. A confirmed link whose record is gone is let go on
    /// the way.
    private func liveLink(
        holding digest: String,
        of hikeID: UUID,
        in context: ModelContext
    ) async throws(HikeLinkFailure) -> String? {
        let candidates = try rows(of: hikeID, in: context)
            .filter { $0.isConfirmed && $0.digest == digest }
            .reversed()
            .map(\.linkID)
        for linkID in candidates {
            if try await publisher.exists(linkID) { return linkID }
            // Stopped on another device before this one heard, or taken
            // down: a link that leads nowhere is never handed out.
            settled.insert(linkID)
            forget([linkID], of: hikeID, in: context)
        }
        return nil
    }

    /// A new link holding `made`, named on the hike before it is saved.
    private func publishNew(
        _ made: (data: Data, digest: String),
        of hikeID: UUID,
        in context: ModelContext
    ) async throws(HikeLinkFailure) -> String {
        let linkID = HikeLink.makeID()
        let row = HikeShareLink(linkID: linkID, hikeID: hikeID, digest: made.digest, createdAt: now())
        context.insert(row)
        do {
            try save(context)
        } catch {
            context.delete(row)
            Self.logger.error("A link's name could not be kept: \(error.localizedDescription, privacy: .public)")
            throw .unavailable
        }
        do throws(HikeLinkFailure) {
            try await publisher.publish(made.data, as: linkID)
        } catch {
            settled.insert(linkID)
            // It may have landed anyway: taken back, and its name let go
            // once it is gone.
            let withdrawal = await publisher.withdraw([linkID])
            forget(withdrawal.gone, of: hikeID, in: context)
            throw error
        }
        settled.insert(linkID)
        // Read again rather than through `row`: a row another device let go
        // while this one saved is gone from the store, and its record has
        // nothing left to name it.
        guard let confirmed = try rows(of: hikeID, in: context).first(where: { $0.linkID == linkID }) else {
            _ = await publisher.withdraw([linkID])
            throw .unavailable
        }
        confirmed.isConfirmed = true
        try? save(context)
        return linkID
    }

    @concurrent
    private static func document(
        from source: HikeLinkDocument.Source
    ) async throws(HikeLinkFailure) -> (data: Data, digest: String) {
        try HikeLinkDocument.make(from: source)
    }

    // MARK: Stopping

    /// Deletes every record `hike` names, and the names that nothing can
    /// bring back — see this file's header. `nil` when every record is gone.
    func stop(_ hike: Hike) async -> HikeLinkFailure? {
        let hikeID = hike.id
        return await inTurn(for: hikeID) { [self] in
            guard let context = hike.modelContext,
                  let linkIDs = try? rows(of: hikeID, in: context).map(\.linkID)
            else { return .unavailable }
            let withdrawal = await publisher.withdraw(linkIDs)
            let settledNow = (try? rows(of: hikeID, in: context))?
                .filter { withdrawal.gone.contains($0.linkID) && isSettled($0) }
                .map(\.linkID) ?? []
            forget(settledNow, of: hikeID, in: context)
            return withdrawal.failure
        }
    }

    private func isSettled(_ row: HikeShareLink) -> Bool {
        row.isConfirmed
            || settled.contains(row.linkID)
            || now().timeIntervalSince(row.createdAt) > Self.settleSeconds
    }

    // MARK: Rows

    private func rows(of hikeID: UUID, in context: ModelContext) throws(HikeLinkFailure) -> [HikeShareLink] {
        do {
            return try HikeShareLink.links(of: hikeID, in: context)
        } catch {
            throw .unavailable
        }
    }

    /// Deletes the rows naming `linkIDs`.
    private func forget(_ linkIDs: some Sequence<String>, of hikeID: UUID, in context: ModelContext) {
        let names = Set(linkIDs)
        guard !names.isEmpty, let rows = try? rows(of: hikeID, in: context) else { return }
        for row in rows where names.contains(row.linkID) {
            context.delete(row)
        }
        try? save(context)
    }

    // MARK: In turn

    /// Runs `work` once every operation queued for `hikeID` before it has
    /// finished.
    private func inTurn<Value: Sendable>(
        for hikeID: UUID,
        _ work: @escaping @MainActor () async -> Value
    ) async -> Value {
        let previous = tails[hikeID]
        queued[hikeID, default: 0] += 1
        busy.insert(hikeID)
        let turn = Task {
            await previous?.value
            return await work()
        }
        let tail = Task { _ = await turn.value }
        tails[hikeID] = tail
        let value = await turn.value
        queued[hikeID, default: 1] -= 1
        if queued[hikeID] == 0 {
            queued[hikeID] = nil
            tails[hikeID] = nil
            busy.remove(hikeID)
        }
        return value
    }
}
