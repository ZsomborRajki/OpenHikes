//
//  HikeLinkRequest.swift
//  OpenHikes
//
//  *Share Link* and *Stop Sharing Link*, from the hike's *Share* menu: what
//  the hiker is shown, and the order the writes happen in.
//
//  ## Making a link
//
//  The *Share* tile turns while the link is made, and takes no taps. Then
//  the link goes on the pasteboard and the system share sheet comes up
//  holding it, so it can be pasted anywhere or sent from the sheet
//  (``HikeLinkPresenter``). A failure is an alert instead.
//
//  1. The document is built off the main actor (``HikeLinkDocument``).
//  2. A link that already holds those very bytes is handed out again, and
//     nothing is saved: tapping twice is one link.
//  3. Otherwise a new id is written onto the hike, unconfirmed, and the
//     store saved, before anything goes out. A record nothing names could
//     never be stopped, and the save's answer can be lost after the record
//     landed (``HikeShareLink``).
//  4. The record is saved, and the link confirmed on the hike.
//  5. A save that fails is withdrawn at once where the network allows, and
//     its id taken off the hike once it is gone.
//
//  ## Stopping
//
//  *Stop Sharing Link* asks first, then deletes every record the hike
//  names, confirmed or not, and clears the column once they are gone. A
//  failure keeps every name, so stopping can be tried again.
//

import Foundation
import OpenHikesData
import os
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

@Observable
final class HikeLinkRequest {
    /// What the hiker is shown.
    enum Stage: Equatable {
        case idle
        /// The link is being made: the *Share* tile turns.
        case creating
        /// The link is made and copied, and the share sheet holds it.
        case ready
        /// Asking whether to stop the hike's links.
        case confirmingStop
        /// Why the last request did not happen.
        case failed(HikeLinkFailure)
    }

    private(set) var stage: Stage = .idle
    /// The link once it is made.
    private(set) var link: String?
    /// The hike's name as the link carries it, over the link in the share
    /// sheet.
    @ObservationIgnored private(set) var linkTitle = ""
    /// Where the *Share* tile is in its window, which the share sheet points
    /// at where it is a popover. Written by the tile as it is laid out, and
    /// read by nothing that draws.
    @ObservationIgnored var anchor = CGRect.zero

    /// Bumped by each request, so one overtaken by another never reaches
    /// what the next one shows.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let copy: @MainActor (String) -> Void
    @ObservationIgnored private let save: @MainActor (ModelContext) throws -> Void

    static let logger = Logger(subsystem: "OpenHikes", category: "HikeLinks")

    init(
        copy: @escaping @MainActor (String) -> Void = HikeLinkRequest.copyToPasteboard,
        save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }
    ) {
        self.copy = copy
        self.save = save
    }

    /// Whether a link is being made, while which the *Share* tile turns and
    /// takes no taps.
    var isCreating: Bool { stage == .creating }

    /// The hiker closed the share sheet, or the alert saying why there is
    /// none.
    func close() {
        switch stage {
        case .ready, .failed: stage = .idle
        case .idle, .creating, .confirmingStop: break
        }
    }

    var isConfirmingStop: Bool {
        get { stage == .confirmingStop }
        set { if !newValue, stage == .confirmingStop { stage = .idle } }
    }

    var failure: HikeLinkFailure? {
        if case .failed(let failure) = stage { return failure }
        return nil
    }

    // MARK: Making a link

    /// Makes a link for `source`, the document of `hike`, or hands out the
    /// one it already has — see this file's header for the order.
    ///
    /// The tile turns from here, before anything is awaited.
    @discardableResult func share(
        _ hike: Hike,
        source: HikeLinkDocument.Source,
        publisher: any HikeLinkPublishing
    ) -> Task<Void, Never> {
        generation += 1
        let request = generation
        stage = .creating
        linkTitle = HikeLinkDocument.title(source.title)
        return Task { await make(request, of: hike, from: source, publisher: publisher) }
    }

    private func make(
        _ request: Int,
        of hike: Hike,
        from source: HikeLinkDocument.Source,
        publisher: any HikeLinkPublishing
    ) async {
        do throws(HikeLinkFailure) {
            let made = try await Self.document(from: source)
            let id = try await linkID(for: made, on: hike, publisher: publisher)
            guard let url = HikeLink.url(for: id) else { throw .unavailable }
            show(url.absoluteString, for: request)
        } catch {
            fail(error, for: request)
        }
    }

    /// The id of a link holding `made`: the hike's own, or a new one saved.
    private func linkID(
        for made: (data: Data, digest: String),
        on hike: Hike,
        publisher: any HikeLinkPublishing
    ) async throws(HikeLinkFailure) -> String {
        if let existing = hike.confirmedShareLink(holding: made.digest) { return existing.id }
        guard hike.isAttached, let context = hike.modelContext else { throw .unavailable }
        let id = HikeLink.makeID()
        hike.shareLinks.append(HikeShareLink(id: id, digest: made.digest, isConfirmed: false))
        do {
            try save(context)
        } catch {
            hike.shareLinks.removeAll { $0.id == id }
            Self.logger.error("A link's name could not be kept: \(error.localizedDescription, privacy: .public)")
            throw .unavailable
        }
        do throws(HikeLinkFailure) {
            try await publisher.publish(made.data, as: id)
        } catch {
            await withdrawAfterFailure(id, on: hike, publisher: publisher)
            throw error
        }
        if let index = hike.shareLinks.firstIndex(where: { $0.id == id }) {
            hike.shareLinks[index].isConfirmed = true
            try? save(context)
        }
        return id
    }

    /// Takes back a record whose save failed, which may have landed anyway,
    /// and lets go of its name once it is gone.
    private func withdrawAfterFailure(_ id: String, on hike: Hike, publisher: any HikeLinkPublishing) async {
        guard (try? await publisher.withdraw([id])) != nil else { return }
        hike.shareLinks.removeAll { $0.id == id }
        if let context = hike.modelContext { try? save(context) }
    }

    @concurrent
    private static func document(
        from source: HikeLinkDocument.Source
    ) async throws(HikeLinkFailure) -> (data: Data, digest: String) {
        try HikeLinkDocument.make(from: source)
    }

    private func show(_ url: String, for request: Int) {
        guard request == generation, stage == .creating else { return }
        copy(url)
        link = url
        stage = .ready
    }

    private func fail(_ failure: HikeLinkFailure, for request: Int) {
        guard request == generation, stage == .creating else { return }
        stage = .failed(failure)
    }

    // MARK: Stopping

    /// Asks whether to stop the hike's links.
    func askToStop() {
        generation += 1
        stage = .confirmingStop
    }

    /// Deletes every record `hike` names, and the names once they are gone.
    func stop(_ hike: Hike, publisher: any HikeLinkPublishing) async {
        generation += 1
        let request = generation
        let ids = hike.shareLinks.map(\.id)
        do throws(HikeLinkFailure) {
            try await publisher.withdraw(ids)
            hike.shareLinks.removeAll { ids.contains($0.id) }
            if let context = hike.modelContext { try? save(context) }
            guard request == generation else { return }
            stage = .idle
        } catch {
            guard request == generation else { return }
            stage = .failed(error)
        }
    }

    // MARK: The pasteboard

    /// Puts `url` on the general pasteboard, as text, which every app
    /// pastes.
    static func copyToPasteboard(_ url: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = url
        #endif
    }
}

extension HikeLinkDocument.Source {
    /// What `hike` is shared as, with the line and places its screen read.
    init(hike: Hike, route: [RouteCoordinate], distanceMeters: Double, places: [TrailPlace]) {
        self.init(
            title: hike.displayTitle,
            date: hike.date,
            recorded: hike.walks?.contains { $0.endReason == .recorded } ?? false,
            tintHex: hike.tintHex,
            route: route,
            distanceMeters: distanceMeters,
            places: places
        )
    }
}
