//
//  CommunityPreviewSession.swift
//  OpenHikes
//
//  One visit to a shared hike's preview: what it has loaded, and the tasks
//  loading it.
//
//  A turn of the phone builds the screen again in the other host, the sheet in
//  portrait and the side panel in landscape. In the screen's own `@State`, that
//  would start the visit over. So ``SheetPresentation`` keeps one of these for
//  each preview on the stack, and the work, which is ``CommunityHikeView``'s,
//  writes in here.
//
//  A visit ends when its route leaves the path, never because a screen went,
//  and so ``end()`` is called from ``SheetPresentation``'s path.
//
//  What the body reads here changes when something lands. The chart's position
//  moves under a finger, so it is a ``TrackerState`` handed on without being
//  read. The tasks are untracked.
//

import Foundation
import Observation
import OpenHikesData

@Observable
final class CommunityPreviewSession: SheetSession {
    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// What the screen is doing. One value, so that it cannot be a failure with
    /// a detail behind it.
    enum Phase {
        case failed(CommunityFailure)
        case loaded(CommunityHikeDetail)
        case loading
    }

    let listing: CommunityListing

    /// This visit, told apart from every other visit to the same listing.
    ///
    /// Two visits must not share a directory: ``end()`` removes a path once
    /// *its own* tasks have finished, and by then the hiker may have opened the
    /// same hike again.
    let visit = UUID()

    var phase = Phase.loading
    /// The elevation profile and the figures. Apart from ``phase``, because the
    /// photographs and the Add button do not wait for them.
    ///
    /// `nil` is a route that has not been walked yet, and a flat profile is a
    /// hike with no elevations.
    var prepared: HikeDetailPreparedContent?
    /// What OpenStreetMap says this route runs on and how hard it is.
    var breakdowns = HikeTrailBreakdowns.empty
    /// A curated route's Wikimedia Commons photographs while they are on their
    /// way, and `nil` before they are asked for and once the answer has landed
    /// or failed.
    var commonsArrivals: CommonsPhotoArrivals?
    /// The elevation chart's scrub position. The screen hands it down without
    /// reading it, so a finger on the chart redraws nothing above the chart.
    let tracker = TrackerState()

    // MARK: The import

    var isImporting = false
    var importFailure: CommunityFailure?
    var existingHike: Hike?
    /// What the import this visit made came to, while some of its photographs
    /// are still missing. A retry copies out of this visit's downloads, so it
    /// can run only here. See ``CommunityPhotoCopy``.
    var photoCopy: CommunityPhotoCopy?
    /// Whether this author was blocked during the visit, so that an import
    /// still running does not open its hike over the list. See
    /// ``CommunityHikeView/performImport(_:)``.
    @ObservationIgnored var wasAuthorBlocked = false

    // MARK: The take-down

    /// Whether a reviewer's take-down is out, for the menu to hold its button.
    var isTakingDown = false
    /// Why a take-down removed nothing.
    var takeDownFailure: CommunityFailure?
    /// What was left when a take-down unlisted the hike and then could not
    /// delete the submission behind it. The opposite of ``takeDownFailure``:
    /// the hike is already gone for everybody.
    var unlistedCleanupFailure: CommunityFailure?

    // MARK: The work

    /// The download. Held, because it writes into the directory ``end()``
    /// removes: a writer nobody waits for would create the directory again
    /// after that, with a stranger's photographs in it. *Try Again* writes to
    /// the same handle.
    @ObservationIgnored private(set) var loadTask: Task<Void, Never>?
    /// The import, which reads photographs out of the directory. ``end()``
    /// waits for it.
    @ObservationIgnored var importTask: Task<Void, Never>?
    /// The trail analysis, held so that leaving stops its requests. ``end()``
    /// does not wait for it, because it uses no file of the visit's.
    @ObservationIgnored var analysisTask: Task<Void, Never>?
    /// The other hikers' photographs. ``end()`` waits for this one, which
    /// writes into the directory.
    @ObservationIgnored var contributionsTask: Task<Void, Never>?
    /// The Wikimedia Commons photographs, on the same terms as
    /// ``contributionsTask``.
    @ObservationIgnored var commonsTask: Task<Void, Never>?
    /// The heights of a curated route, on the same terms as ``analysisTask``.
    /// The import does not wait for them either: see
    /// ``CommunityHikeView/loadHeights(along:)``.
    @ObservationIgnored var heightsTask: Task<Void, Never>?
    /// Whether the route has left the path. Nothing starts after it has.
    @ObservationIgnored private(set) var hasEnded = false

    init(listing: CommunityListing) {
        self.listing = listing
    }

    /// Where this visit's downloads live, until ``end()`` removes them.
    var downloadDirectory: URL {
        CommunityStaging.previewDirectory(of: listing, in: visit)
    }

    /// Starts the visit's load, unless it has started already. Every screen
    /// that comes up for the visit asks, and one that failed stays failed until
    /// ``reload(_:)``.
    ///
    /// Leaves ``phase`` alone: it is not `Equatable`, so writing `.loading`
    /// again would run the screen's body in the middle of its push.
    func startLoading(_ load: @escaping @MainActor () async -> Void) {
        guard loadTask == nil, !hasEnded else { return }
        loadTask = Task { await load() }
    }

    /// Starts the load again, on the same handle — *Try Again*.
    func reload(_ load: @escaping @MainActor () async -> Void) {
        guard !hasEnded else { return }
        phase = .loading
        loadTask = Task { await load() }
    }

    /// Asks `transport` to take the hike down, keeping what it answers here.
    /// Answers `nil` when the transport threw or a take-down is already out.
    ///
    /// Not cancelled by ``end()``: a take-down that was confirmed is finished
    /// whether or not anybody is looking.
    func takeDown(through transport: any CommunityTransporting) async -> CommunityTakedownOutcome? {
        guard !isTakingDown else { return nil }
        isTakingDown = true
        defer { isTakingDown = false }
        do {
            let outcome = try await transport.takeDown(listing)
            if case .unlisted(let cleanupFailure) = outcome {
                unlistedCleanupFailure = cleanupFailure
            }
            return outcome
        } catch {
            takeDownFailure = CommunityFailure(error)
            return nil
        }
    }

    /// Takes in one report of how the Commons photographs are coming along, and
    /// puts any that may be shown now on the detail as it stands. Ignored once
    /// ``commonsArrivals`` is `nil`.
    ///
    /// - Returns: The detail when photographs joined it, for the map's pins,
    ///   and `nil` when none did.
    func record(_ progress: CommonsRouteProgress) -> CommunityHikeDetail? {
        guard var arrivals = commonsArrivals else { return nil }
        let ready = arrivals.record(progress)
        commonsArrivals = arrivals
        guard !ready.isEmpty, case .loaded(var detail) = phase else { return nil }
        detail.commonsPhotos += ready
        phase = .loaded(detail)
        return detail
    }

    /// The route has left the path: stops what is still downloading or asking,
    /// and removes the downloads once nothing is using them.
    ///
    /// The import is waited for because it still reads them, and the three
    /// downloads because they still write them. Cancelling the downloads first
    /// keeps that wait short.
    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        loadTask?.cancel()
        contributionsTask?.cancel()
        commonsTask?.cancel()
        // Neither writes into the directory, so nothing waits for them.
        analysisTask?.cancel()
        heightsTask?.cancel()
        CommunityHikeView.discardDownloads(
            at: downloadDirectory,
            after: [loadTask, importTask, contributionsTask, commonsTask]
        )
    }
}
