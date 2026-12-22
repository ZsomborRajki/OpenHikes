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
//  3. The account is asked about, then a new row is written, unconfirmed,
//     and the store saved, before anything goes out (``HikeShareLink``).
//     Nothing stands between the row and the start of its save, which ends
//     within its time limit (``CloudKitHikeLinkTransport/publishTimeout``).
//  4. The record is saved, and the row confirmed. A hike deleted while it
//     saved has the record taken back instead.
//  5. A save that fails is withdrawn at once, in case it landed, and its row
//     is kept: a save given up on here can still land after the delete.
//
//  ## When a name can go
//
//  A row goes once its record is gone *and* nothing can bring it back:
//
//  - it is confirmed, so its save is over;
//  - its save landed here, in this launch;
//  - or this device first saw it more than ``settleSeconds`` ago
//    (``HikeLinkSighting``), by its own clock, which bounds any save that
//    began before it could be seen, whichever device sent it.
//
//  A stop that has to keep a name says so (``HikeLinkFailure/stillSaving``),
//  and the launch sweep lets the name go once its time is up.
//
//  ## Deleted hikes
//
//  A hike's links outlive it unless they are stopped, so the device that
//  deletes a hike stops them: `HikeDeletion` writes a ``DeletedHikeLinks``
//  in the same save, the deletion's own stop follows at once, and every
//  launch tries again. Only the deleting device does this, because another
//  can hold a link's row before the hike has reached it.
//
//  The note is kept for ``lateRowSeconds`` even when the hike names no link,
//  because the row of one made on another device can arrive after the
//  deletion. A note an earlier build wrote has no date, and is given one the
//  first time it could otherwise go.
//
//  ## In turn
//
//  A hike's shares and stops run one after another, each waiting for the
//  one before it, wherever they were asked from. Leaving a hike's screen
//  leaves its save running, and a stop asked for from the screen opened
//  after would otherwise delete a record before its save landed.
//

import Foundation
import OpenHikesData
import os
import SwiftData

@Observable
final class HikeLinkSharing {
    /// What a hike's queue is doing, which the *Share* tile says.
    enum Activity: Equatable {
        case sharing
        case stopping
    }

    /// How long after it was first seen a link's save may still land: the
    /// save's own time limit, and margin for a request the server took in
    /// just before it.
    static let settleSeconds: TimeInterval = 600

    /// How long after a hike was deleted here the row of a link made on
    /// another device may still arrive: 30 days.
    static let lateRowSeconds: TimeInterval = 30 * 24 * 60 * 60

    /// What each hike with a share or stop running or waiting was last asked
    /// to do.
    private(set) var activities: [UUID: Activity] = [:]

    @ObservationIgnored let publisher: any HikeLinkPublishing
    @ObservationIgnored private let save: @MainActor (ModelContext) throws -> Void
    @ObservationIgnored private let now: @MainActor () -> Date
    /// The last operation queued for each hike, which the next one waits on.
    @ObservationIgnored private var tails: [UUID: Task<Void, Never>] = [:]
    /// How many operations each hike has running or waiting.
    @ObservationIgnored private var queued: [UUID: Int] = [:]
    /// Links whose save landed in this launch: nothing can bring one back.
    @ObservationIgnored private var landed: Set<String> = []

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

    /// What `hikeID`'s queue is doing, or `nil` while it is idle.
    func activity(of hikeID: UUID) -> Activity? { activities[hikeID] }

    /// How many operations `hikeID` has running or waiting.
    func operations(for hikeID: UUID) -> Int { queued[hikeID] ?? 0 }

    // MARK: Making a link

    /// The id of a link to `source`, the document of `hike`: the one it
    /// already has, or a new one saved.
    func share(_ hike: Hike, source: HikeLinkDocument.Source) async -> Result<String, HikeLinkFailure> {
        let hikeID = hike.id
        return await inTurn(for: hikeID, .sharing) { [self] in
            do throws(HikeLinkFailure) {
                let made = try await Self.document(from: source)
                guard hike.isAttached, let context = hike.modelContext else { throw .unavailable }
                if let existing = try await liveLink(holding: made.digest, of: hikeID, in: context) {
                    return .success(existing)
                }
                try await publisher.checkAccount()
                // Asked again after every wait: a hike deleted meanwhile is
                // never given a link.
                guard hike.isAttached else { throw .unavailable }
                return .success(try await publishNew(made, of: hike, in: context))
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
            // down: a link that leads nowhere is never handed out. Confirmed,
            // so nothing can bring it back.
            forget([linkID], of: hikeID, in: context)
        }
        return nil
    }

    /// A new link holding `made`, named on the hike before it is saved.
    private func publishNew(
        _ made: (data: Data, digest: String),
        of hike: Hike,
        in context: ModelContext
    ) async throws(HikeLinkFailure) -> String {
        let hikeID = hike.id
        let linkID = HikeLink.makeID()
        let row = HikeShareLink(linkID: linkID, hikeID: hikeID, digest: made.digest, createdAt: now())
        let sighting = HikeLinkSighting(linkID: linkID, firstSeen: now())
        context.insert(row)
        context.insert(sighting)
        do {
            try save(context)
        } catch {
            context.delete(row)
            context.delete(sighting)
            Self.logger.error("A link's name could not be kept: \(error.localizedDescription, privacy: .public)")
            throw .unavailable
        }
        do throws(HikeLinkFailure) {
            try await publisher.publish(made.data, as: linkID)
        } catch {
            // Taken back in case it landed. The name stays all the same,
            // because a save given up on here can still land after this.
            _ = await publisher.withdraw([linkID])
            throw error
        }
        landed.insert(linkID)
        // Read again rather than through `row`: the hike deleted, here or on
        // another device, or the row let go elsewhere, while the record saved.
        // A record with nothing left to show is taken back.
        guard hike.isAttached,
              let confirmed = try rows(of: hikeID, in: context).first(where: { $0.linkID == linkID })
        else {
            let withdrawal = await publisher.withdraw([linkID])
            forget(withdrawal.gone, of: hikeID, in: context)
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

    /// Deletes every record `hike` names, and the names nothing can bring
    /// back. `nil` when every link is stopped and let go.
    func stop(_ hike: Hike) async -> HikeLinkFailure? {
        let hikeID = hike.id
        return await inTurn(for: hikeID, .stopping) { [self] in
            guard let context = hike.modelContext else { return .unavailable }
            return await withdrawAll(of: hikeID, in: context)
        }
    }

    /// Stops the links of `hikeID`, deleted on this device, and lets its
    /// ``DeletedHikeLinks`` go once none is left and none is still expected.
    func stopLinks(ofDeletedHike hikeID: UUID, in context: ModelContext) async {
        await inTurn(for: hikeID, .stopping) { [self] in
            _ = await withdrawAll(of: hikeID, in: context)
            guard (try? rows(of: hikeID, in: context))?.isEmpty == true else { return }
            let notes = (try? context.fetch(FetchDescriptor(predicate: #Predicate<DeletedHikeLinks> { note in
                note.hikeID == hikeID
            }))) ?? []
            var changed = false
            for note in notes {
                if let deletedAt = note.deletedAt {
                    guard now().timeIntervalSince(deletedAt) > Self.lateRowSeconds else { continue }
                    context.delete(note)
                } else {
                    note.deletedAt = now()
                }
                changed = true
            }
            if changed { try? save(context) }
        }
    }

    /// Once a launch: stops the links of every hike deleted here that has
    /// some by now, and lets go of every unconfirmed link whose save is over.
    func sweep(in context: ModelContext) async {
        let deleted = Set(((try? context.fetch(FetchDescriptor<DeletedHikeLinks>())) ?? []).map(\.hikeID))
        for hikeID in deleted {
            await stopLinks(ofDeletedHike: hikeID, in: context)
        }
        let unconfirmed = (try? context.fetch(FetchDescriptor(predicate: #Predicate<HikeShareLink> { link in
            !link.isConfirmed
        }))) ?? []
        for hikeID in Set(unconfirmed.map(\.hikeID)).subtracting(deleted) {
            await inTurn(for: hikeID, .stopping) { [self] in
                await withdrawSettledUnconfirmed(of: hikeID, in: context)
            }
        }
        forgetStraySightings(in: context)
    }

    /// Deletes every record `hikeID` names, then the names that can go.
    private func withdrawAll(of hikeID: UUID, in context: ModelContext) async -> HikeLinkFailure? {
        guard let linkIDs = try? rows(of: hikeID, in: context).map(\.linkID) else { return .unavailable }
        guard !linkIDs.isEmpty else { return nil }
        let seen = sightings(of: linkIDs, in: context)
        let withdrawal = await publisher.withdraw(linkIDs)
        let gone = (try? rows(of: hikeID, in: context))?.filter { withdrawal.gone.contains($0.linkID) } ?? []
        let canGo = gone.filter { isSettled($0, seen: seen) }
        forget(canGo.map(\.linkID), of: hikeID, in: context)
        if let failure = withdrawal.failure { return failure }
        return canGo.count < gone.count ? .stillSaving : nil
    }

    /// Withdraws the unconfirmed links of `hikeID` whose saves are over, and
    /// lets their names go: what a failed save, or a launch that died while
    /// one ran, left behind.
    private func withdrawSettledUnconfirmed(of hikeID: UUID, in context: ModelContext) async {
        guard let unconfirmed = try? rows(of: hikeID, in: context).filter({ !$0.isConfirmed }) else { return }
        let seen = sightings(of: unconfirmed.map(\.linkID), in: context)
        let settled = unconfirmed.filter { isSettled($0, seen: seen) }.map(\.linkID)
        guard !settled.isEmpty else { return }
        let withdrawal = await publisher.withdraw(settled)
        forget(withdrawal.gone, of: hikeID, in: context)
    }

    private func isSettled(_ row: HikeShareLink, seen: [String: Date]) -> Bool {
        guard !row.isConfirmed, !landed.contains(row.linkID) else { return true }
        guard let firstSeen = seen[row.linkID] else { return false }
        return now().timeIntervalSince(firstSeen) > Self.settleSeconds
    }

    // MARK: Rows and sightings

    private func rows(of hikeID: UUID, in context: ModelContext) throws(HikeLinkFailure) -> [HikeShareLink] {
        do {
            return try HikeShareLink.links(of: hikeID, in: context)
        } catch {
            throw .unavailable
        }
    }

    /// When this device first saw each of `linkIDs`, recording now for any
    /// it sees for the first time.
    private func sightings(of linkIDs: [String], in context: ModelContext) -> [String: Date] {
        let names = Set(linkIDs)
        let known = ((try? context.fetch(FetchDescriptor<HikeLinkSighting>())) ?? [])
            .filter { names.contains($0.linkID) }
        var seen = Dictionary(known.map { ($0.linkID, $0.firstSeen) }, uniquingKeysWith: min)
        for linkID in names where seen[linkID] == nil {
            let sighting = HikeLinkSighting(linkID: linkID, firstSeen: now())
            context.insert(sighting)
            seen[linkID] = sighting.firstSeen
        }
        try? save(context)
        return seen
    }

    /// Deletes the rows naming `linkIDs`, and their sightings.
    private func forget(_ linkIDs: some Sequence<String>, of hikeID: UUID, in context: ModelContext) {
        let names = Set(linkIDs)
        guard !names.isEmpty, let rows = try? rows(of: hikeID, in: context) else { return }
        for row in rows where names.contains(row.linkID) {
            context.delete(row)
        }
        let sightings = (try? context.fetch(FetchDescriptor<HikeLinkSighting>())) ?? []
        for sighting in sightings where names.contains(sighting.linkID) {
            context.delete(sighting)
        }
        try? save(context)
    }

    /// Deletes the sightings of links no row names any more: stopped on
    /// another device.
    private func forgetStraySightings(in context: ModelContext) {
        guard let rows = try? context.fetch(FetchDescriptor<HikeShareLink>()),
              let sightings = try? context.fetch(FetchDescriptor<HikeLinkSighting>()) else { return }
        let named = Set(rows.map(\.linkID))
        let stray = sightings.filter { !named.contains($0.linkID) }
        guard !stray.isEmpty else { return }
        stray.forEach(context.delete)
        try? save(context)
    }

    // MARK: In turn

    /// Runs `work` once every operation queued for `hikeID` before it has
    /// finished.
    private func inTurn<Value: Sendable>(
        for hikeID: UUID,
        _ activity: Activity,
        _ work: @escaping @MainActor () async -> Value
    ) async -> Value {
        let previous = tails[hikeID]
        queued[hikeID, default: 0] += 1
        activities[hikeID] = activity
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
            activities[hikeID] = nil
        }
        return value
    }
}
