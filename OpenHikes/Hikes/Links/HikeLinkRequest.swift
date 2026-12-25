//
//  HikeLinkRequest.swift
//  OpenHikes
//
//  *Share Link* and *Stop Sharing Link* as one hike's screen shows them: what
//  comes up, and when. The writes are ``HikeLinkSharing``'s.
//
//  The pasteboard is written only as the share sheet comes up, never when the
//  link lands. A hiker who left the screen or the app while it was made is
//  shown nothing and has nothing copied, and the link is kept on the hike all
//  the same.
//

import Foundation
import OpenHikesData
#if canImport(UIKit)
import UIKit
#endif

@Observable
final class HikeLinkRequest {
    enum Stage: Equatable {
        case idle
        case creating
        /// The link is made, and is handed out as the share sheet comes up.
        case ready(String)
        case confirmingStop
        case failed(HikeLinkFailure)
    }

    private(set) var stage: Stage = .idle
    /// The hike's name as the link carries it.
    @ObservationIgnored private(set) var linkTitle = ""
    /// Where the *Share* tile is in the view that hosts it, which the share
    /// sheet points at where it is a popover. Written as the tile is laid out,
    /// and read by nothing that draws.
    @ObservationIgnored var anchor = CGRect.zero

    /// Bumped by each request, so one overtaken by another never reaches what
    /// the next one shows.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let copy: @MainActor (String) -> Void

    init(copy: @escaping @MainActor (String) -> Void = HikeLinkRequest.copyToPasteboard) {
        self.copy = copy
    }

    /// The hiker closed the share sheet, or the alert saying why there is none.
    func close() {
        switch stage {
        case .ready, .failed: stage = .idle
        case .idle, .creating, .confirmingStop: break
        }
    }

    /// Leaving the row cancels the presentation, while the link's save runs on.
    func leaveScreen() {
        generation += 1
        stage = .idle
    }

    /// The transition must neither keep this row's request alive nor present
    /// a later request, even one for the same link.
    func afterTransition(_ show: @escaping @MainActor (HikeLinkRequest) -> Void) -> @MainActor () -> Void {
        let request = generation
        return { [weak self] in
            guard let self, request == generation else { return }
            show(self)
        }
    }

    var isConfirmingStop: Bool {
        get { stage == .confirmingStop }
        set { if !newValue, stage == .confirmingStop { stage = .idle } }
    }

    // MARK: Making a link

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
            let result = await sharing.share(hike, source: source)
            guard request == generation, stage == .creating else { return }
            switch result {
            case .success(let linkID):
                stage = HikeLink.url(for: linkID).map { .ready($0.absoluteString) } ?? .failed(.unavailable)
            case .failure(let failure):
                stage = .failed(failure)
            }
        }
    }

    /// Puts the link on the pasteboard and returns it, as the share sheet
    /// holding it comes up.
    func handOut() -> String? {
        guard case .ready(let link) = stage else { return nil }
        copy(link)
        return link
    }

    // MARK: Stopping

    func askToStop() {
        generation += 1
        stage = .confirmingStop
    }

    func stop(_ hike: Hike, through sharing: HikeLinkSharing) async {
        generation += 1
        let request = generation
        let refusal = await sharing.stop(hike)
        guard request == generation else { return }
        stage = refusal.map(Stage.failed) ?? .idle
    }

    // MARK: The pasteboard

    /// As text, which every app pastes.
    static func copyToPasteboard(_ url: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = url
        #endif
    }
}

extension HikeLinkDocument.Source {
    /// What `hike` is shared as, with the line its screen read and what the
    /// screen has measured of its places.
    init(
        hike: Hike,
        route: [RouteCoordinate],
        distanceMeters: Double,
        placeAnchors: [UUID: TrailPlaceAnchor] = [:]
    ) {
        self.init(
            title: hike.displayTitle,
            date: hike.date,
            recorded: hike.walks?.contains { $0.endReason == .recorded } ?? false,
            tintHex: hike.tintHex,
            route: route,
            distanceMeters: distanceMeters,
            places: hike.places,
            placeAnchors: placeAnchors
        )
    }
}
