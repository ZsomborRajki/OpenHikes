//
//  HikeLinkRequest.swift
//  OpenHikes
//
//  *Share Link* and *Stop Sharing Link* as one hike's screen shows them:
//  what comes up, and when. The writes, and the order they happen in, are
//  ``HikeLinkSharing``'s, shared by every screen of the launch.
//
//  The *Share* tile turns while the hike has a share or stop under way,
//  wherever it was asked from, and takes no taps. Once a link is made, the
//  system share sheet comes up holding it, and the link goes on the
//  pasteboard as it does (``HikeLinkPresenter``), so it can be pasted
//  anywhere or sent from the sheet. A failure is an alert instead.
//
//  The pasteboard is written only as the sheet comes up, never when the link
//  lands: a screen left, or an app the hiker went to, while the link was made
//  shows nothing and copies nothing, and the link is kept on the hike all the
//  same.
//

import Foundation
import OpenHikesData
#if canImport(UIKit)
import UIKit
#endif

@Observable
final class HikeLinkRequest {
    /// What the hiker is shown.
    enum Stage: Equatable {
        case idle
        /// The link is being made.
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
    /// Where the *Share* tile is in the view that hosts it, which the share
    /// sheet points at where it is a popover. Written by the tile as it is
    /// laid out, and read by nothing that draws.
    @ObservationIgnored var anchor = CGRect.zero

    /// Bumped by each request, so one overtaken by another never reaches
    /// what the next one shows.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let copy: @MainActor (String) -> Void

    init(copy: @escaping @MainActor (String) -> Void = HikeLinkRequest.copyToPasteboard) {
        self.copy = copy
    }

    /// The hiker closed the share sheet, or the alert saying why there is
    /// none.
    func close() {
        switch stage {
        case .ready, .failed: stage = .idle
        case .idle, .creating, .confirmingStop: break
        }
    }

    var failure: HikeLinkFailure? {
        if case .failed(let failure) = stage { return failure }
        return nil
    }

    var isConfirmingStop: Bool {
        get { stage == .confirmingStop }
        set { if !newValue, stage == .confirmingStop { stage = .idle } }
    }

    // MARK: Making a link

    /// Makes a link for `source`, the document of `hike`, through `sharing`.
    /// The stage moves before anything is awaited.
    @discardableResult func share(
        _ hike: Hike,
        source: HikeLinkDocument.Source,
        through sharing: HikeLinkSharing
    ) -> Task<Void, Never> {
        generation += 1
        let request = generation
        stage = .creating
        linkTitle = HikeLinkDocument.title(source.title)
        return Task {
            switch await sharing.share(hike, source: source) {
            case .success(let linkID):
                guard let url = HikeLink.url(for: linkID) else { return fail(.unavailable, for: request) }
                show(url.absoluteString, for: request)
            case .failure(let failure):
                fail(failure, for: request)
            }
        }
    }

    private func show(_ url: String, for request: Int) {
        guard request == generation, stage == .creating else { return }
        link = url
        stage = .ready
    }

    /// Puts the link on the pasteboard and returns it, as the share sheet
    /// holding it comes up.
    func handOut() -> String? {
        guard stage == .ready, let link else { return nil }
        copy(link)
        return link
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

    /// Stops every link of `hike` through `sharing`.
    func stop(_ hike: Hike, through sharing: HikeLinkSharing) async {
        generation += 1
        let request = generation
        let refusal = await sharing.stop(hike)
        guard request == generation else { return }
        stage = refusal.map(Stage.failed) ?? .idle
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
