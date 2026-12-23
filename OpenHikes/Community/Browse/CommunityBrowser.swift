//
//  CommunityBrowser.swift
//  OpenHikes
//
//  The published hikes and OpenStreetMap routes the sheet is showing, and the
//  one place that decides when to ask for more. When that is:
//  ``CommunityQueryPolicy``. What a question reaches: ``CommunityNearbyScope``.
//
//  A stable `@Observable` reference type, because the map feeds it a region on
//  every pan. The region is `@ObservationIgnored` and only the results are
//  observed.
//
//  Two questions are kept apart throughout, each with its own rows and task:
//  what is near an area, and what is called this. An answer to one never
//  touches the other's.
//
//  Blocked authors are taken out where the rows are read, once for both lists,
//  so a block shows at once and undoing one needs no request.
//

import CoreLocation
import Foundation
import MapKit
import Observation
import OpenHikesData
import os

/// What the community section is currently able to say.
enum CommunityBrowseState: Equatable {
    case failed(CommunityFailure)
    /// Nothing has been asked for: the tab is away, or no region has been asked
    /// about yet.
    case idle
    /// The last request finished. An empty list here means there is nothing
    /// near there.
    case loaded
    /// A request is in flight and there are no rows to keep on screen.
    case loading
    /// A request is in flight over results that are already on screen.
    case refreshing
}

/// A title search: the normalized words, and the area its routes from
/// OpenStreetMap were looked for in. Two are the same question only when both
/// agree.
nonisolated private struct CommunityTitleRequest: Equatable, Sendable {
    var title: String
    var area: CommunitySearchArea?
}

@MainActor
@Observable
final class CommunityBrowser {
    @ObservationIgnored private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "Community"
    )

    /// How many rows a title search asks for. A nearby one asks by its area:
    /// see ``CommunityQueryPolicy/resultLimit(for:)``.
    private static let resultLimit = CommunityQueryPolicy.resultLimit

    /// What the *Community* tab's list draws: the answer to the last nearby
    /// question, with blocked authors taken out.
    ///
    /// Empty while the tab is away, over rows that are still held: the map
    /// observes this and has no other signal to take the pins and lines down.
    var nearbyListings: [CommunityListing] {
        isBrowsing ? blockList.excludingBlocked(nearbyResults) : []
    }
    /// What the search results draw: hikes and routes found by the name the
    /// hiker typed. Nothing the map does touches this.
    var matchingListings: [CommunityListing] { blockList.excludingBlocked(matchingResults) }

    /// Both answers as they came back, blocked authors included.
    private var nearbyResults: [CommunityListing] = []
    private var matchingResults: [CommunityListing] = []

    /// Each nearby listing's thinned route, by listing. Beside the rows and not
    /// in them, because they arrive in a request of their own that can fail
    /// alone.
    private var nearbyOutlines: [String: CommunityOutline] = [:]
    /// Routes that landed while the tab was away, for ``startBrowsing()`` to
    /// draw. Not observed, because a search result's row reads
    /// ``nearbyOutlines`` with the tab away too.
    @ObservationIgnored private var awayRoutes: [String: [RouteCoordinate]] = [:]

    /// The hike whose preview is open, once its route has loaded. `nil` until
    /// then, and the map goes on showing its faded outline.
    private var previewedRoute: CommunityRouteLine?
    /// The pins for the open preview's photographs, once they have arrived.
    /// Never another listing's: a page of results would be too many pictures to
    /// download.
    ///
    /// They go in the same calls that retire the line, so that no pin outlives
    /// the file behind it. See ``CommunityPreviewPhoto/fileURL``.
    private(set) var photoPins: [CommunityPreviewPhoto] = []
    /// Which photo pin the map should open the callout on, or `nil` if nothing
    /// has asked.
    private(set) var photoPinSelection: CommunityPhotoPinSelection?
    @ObservationIgnored private var nextPhotoPinSelectionToken = 0
    /// What a tap on a photo pin's picture opens, handed the photograph's file.
    /// Registered by the preview's screen, and retired with the pins.
    @ObservationIgnored private var previewPhotoOpener: ((URL) -> Void)?
    /// Where the callouts' pictures are known to the full-screen gallery — see
    /// ``PhotoMapPinController/gallerySources``.
    @ObservationIgnored var gallerySources: PhotoGallerySources?
    /// Where the open preview's elevation chart is pointing on its route. A
    /// ``RouteHighlight``, because a finger drags it at display rate and
    /// nothing that reads this browser may wake for it. Its own, because the
    /// hike's belongs to the hiker's selected route.
    private let previewScrub = RouteHighlight()
    /// Which preview is open, whether or not its route has arrived. The later
    /// calls are matched against it: a screen replaced by another push goes
    /// away *after* the new one appears, and an unmatched close would clear the
    /// new one.
    @ObservationIgnored private var previewedListingID: String?
    /// How the nearby request is getting on. A title search that fails draws no
    /// rows and is logged: it must not put an error over a nearby list that is
    /// good.
    private(set) var state: CommunityBrowseState = .idle
    /// Whether a nearby answer is on its way, either half of it: it stays true
    /// over the half that landed first. The outlines are not counted, because
    /// the rows and pins are already up by then.
    var isSearching: Bool { state == .loading || state == .refreshing }
    /// Whether the *Community* tab is selected, which is what opts the hiker
    /// in. The ``MapSheetList`` picker is bound to this rather than to state of
    /// its own, which could disagree.
    private(set) var isBrowsing = false
    /// Whether the map is zoomed out past
    /// ``CommunityQueryPolicy/maximumRadiusMeters``, so that a search would ask
    /// nothing and the pill and the list say to zoom in. False while the tab is
    /// away.
    ///
    /// Written on every settle and read by views that are always on screen,
    /// which hold still because `@Observable` drops a write of the same value.
    private(set) var isTooFarOut = false
    /// What the last search that asked for OpenStreetMap trails has to say
    /// about them, drawn under the *Search this area* pill. The rows are real
    /// whatever it says, so it is no ``CommunityBrowseState``.
    ///
    /// Written only by a ``CommunityNearbyScope/withCuratedTrails`` answer, so
    /// that a refill after a block cannot clear a limit still running.
    private(set) var curatedNotice: CuratedTrailNotice?
    /// What of ``curatedNotice`` the held rows take back on screen when the tab
    /// opens over them again: see ``CuratedTrailNotice/keptWithRows``.
    @ObservationIgnored private var heldNotice: CuratedTrailNotice?

    /// Where the hiker has put community rows by hand, by listing id. In memory
    /// only: kept on disk, it would outlive the answer it was made for.
    var handOrder: [String: Int] = [:]
    /// Whether the community list is in reorder mode.
    var isReordering = false
    /// What to call the area the rows are about. `nil` until something has
    /// answered, and in a launch with no ``areaNames``.
    private(set) var areaName: String?

    /// The last region the map settled on. Written on every pan, so nothing
    /// that draws may depend on it.
    @ObservationIgnored private var latestRegion: MKCoordinateRegion?
    /// The area ``nearbyResults`` came back for. Written when results *land*,
    /// never when a request starts, and kept over a failure as the rows are.
    ///
    /// It is what a refill after a block asks about, and the only area
    /// ``areaName`` may describe.
    @ObservationIgnored private var resultsArea: CommunitySearchArea?
    /// The area a name is being resolved for, and the name once there is one.
    /// Apart from ``areaName``, because the name and the rows are two requests
    /// that can fail separately.
    @ObservationIgnored private var pendingArea: CommunitySearchArea?
    @ObservationIgnored private var pendingName: String?
    /// Whether opening the tab is still waiting for a region to ask about: the
    /// map had reported none, or one above the ceiling.
    @ObservationIgnored private var wantsFirstRegion = false
    @ObservationIgnored private let transport: (any CommunityTransporting)?
    /// `nil` for a launch that must not reach the network. See
    /// ``CommunityAreaNaming``.
    @ObservationIgnored private let areaNames: (any CommunityAreaNaming)?
    /// The hiker's own block list. The reference never changes, so it is not
    /// observed. What a body reading ``nearbyListings`` tracks is the list's
    /// own state, which is how a block made on a pushed screen redraws the rows
    /// under it.
    @ObservationIgnored let blockList: CommunityBlockList
    /// One task per question: a typed search must not cancel the map's request,
    /// nor the other way round.
    @ObservationIgnored private var nearbyTask: Task<Void, Never>?
    @ObservationIgnored private var matchTask: Task<Void, Never>?
    /// The normalized words in the field. Changed only by
    /// ``prepareTitleSearch(matching:)``, which clears ``requestedTitle`` with
    /// it.
    @ObservationIgnored private var titleQuery = ""
    /// The title search last asked. Asking it again reuses the answer. `nil`
    /// once the answer failed or missed a square, so that the field can ask the
    /// same again.
    @ObservationIgnored private var requestedTitle: CommunityTitleRequest?
    @ObservationIgnored private var nameTask: Task<Void, Never>?
    /// The outline fetches for the rows the nearby list holds. More than one,
    /// because the merged answer asks only for the rows its first half did not
    /// bring. Apart from the nearby task, so that the lines never delay the
    /// rows.
    @ObservationIgnored private var outlineTasks: [Task<Void, Never>] = []
    /// The listings those requests cover, landed or in flight. See
    /// ``requestOutlines(for:keepingHeld:)``.
    @ObservationIgnored private var outlinedIDs: Set<String> = []
    /// Whether the rows on screen are the first half of a nearby answer whose
    /// other half has not landed. They have a ``resultsArea``, and must not be
    /// mistaken for the whole answer by ``stopBrowsing()`` or
    /// ``refreshAfterBlock()``.
    @ObservationIgnored private var awaitingOtherHalf = false
    /// Where a tapped map pin goes. Set by ``OpenHikesView``, which owns the
    /// sheet's navigation path.
    @ObservationIgnored private var openListing: ((CommunityListing) -> Void)?
    /// Where a tapped photo pin goes. See
    /// `CommunityBrowser+CommonsPhotos.swift`.
    @ObservationIgnored var openCommonsPhoto: ((CommonsPhoto) -> Void)?
    /// And a tapped group of them.
    @ObservationIgnored var openCommonsPhotos: (([CommonsPhoto]) -> Void)?

    /// What Wikimedia Commons has photographed in the area the list answers
    /// about, asked by the same questions.
    @ObservationIgnored let areaPhotos: CommunityCommonsPhotos

    /// - Parameter transport: `nil` for a launch that must not reach CloudKit.
    ///   Every entry point is then a no-op.
    /// - Parameter areaNames: `nil` for those same launches, and for a caller
    ///   that does not care what the area is called.
    /// - Parameter areaPhotos: `nil` for one that never asks.
    init(
        transport: (any CommunityTransporting)?,
        blockList: CommunityBlockList,
        areaNames: (any CommunityAreaNaming)? = nil,
        areaPhotos: CommunityCommonsPhotos? = nil
    ) {
        self.transport = transport
        self.blockList = blockList
        self.areaNames = areaNames
        self.areaPhotos = areaPhotos ?? CommunityCommonsPhotos()
    }

    /// Requests that reached the transport: what proves that a pan makes none.
    @ObservationIgnored private(set) var issuedRequests = 0

    /// Requests that have not landed yet, of either question and the outline
    /// fetches. What a suite waits on: ``state`` covers the nearby request
    /// alone.
    @ObservationIgnored private(set) var requestsInFlight = 0

    /// Whether this launch can reach the community at all. The tab and the
    /// share button are *absent* when it is false, not disabled. See
    /// ``OpenHikesModel/makeCommunityTransport(retryDeadline:)``.
    var hasTransport: Bool { transport != nil }

    // MARK: - The map

    /// The map came to rest. Called from `MapView.Coordinator`, never from a
    /// SwiftUI body.
    ///
    /// `region` is the map above the sheet, not the whole view. The coordinator
    /// also calls this just before the pill's tap is handled. See
    /// ``MapView/Coordinator/areaSearchRegionForTap(of:within:)``.
    ///
    /// Asks nothing, except for the one request opening the tab may still be
    /// owed.
    func regionDidSettle(_ region: MKCoordinateRegion) {
        latestRegion = region
        guard isBrowsing else { return }
        let area = CommunityQueryPolicy.searchArea(for: region)
        isTooFarOut = area == nil
        guard wantsFirstRegion else { return }
        guard let area else {
            // Nothing is asked until the hiker zooms in, so the spinner comes
            // down. The request is still owed.
            state = .loaded
            return
        }
        wantsFirstRegion = false
        search(area)
    }

    /// Asks about the area the map is showing: what *Search this area* and *Try
    /// Again* run. Above the zoom ceiling it asks nothing.
    func searchVisibleArea() {
        // A second search cannot arrive sooner, because
        // ``perform(_:describing:about:matching:from:_:)`` waits for the one it
        // supersedes. It would only spend another Overpass request.
        guard isBrowsing, !isSearching, let latestRegion,
              let area = CommunityQueryPolicy.searchArea(for: latestRegion) else { return }
        search(area)
    }

    // MARK: - Opting in

    /// Turns the community list on, and asks about wherever the map is. The
    /// tab's selection is the confirmation.
    ///
    /// Not when the last visit's rows are still here: they stand under the name
    /// of the area they are about, and the pill is there for a map that has
    /// moved since.
    func startBrowsing() {
        guard !isBrowsing else { return }
        isBrowsing = true
        if !awayRoutes.isEmpty {
            keepOutlines(of: awayRoutes)
            awayRoutes = [:]
        }
        if resultsArea != nil {
            // Not `nearbyResults.isEmpty`: an area with no hikes in it is an
            // answer too.
            curatedNotice = heldNotice
            state = .loaded
        } else {
            // The tap still asks, however long the map takes to report a region
            // narrow enough. Left to the pill, the area would sit under *No
            // community hikes here* with nobody having looked.
            wantsFirstRegion = true
            if latestRegion == nil { state = .loading }
        }
        if let latestRegion { regionDidSettle(latestRegion) }
    }

    /// Puts the community list away: what leaving the tab runs.
    ///
    /// The rows, their outlines and the area they answer stay, so that coming
    /// back costs no request. So the requests still out for the rows' lines and
    /// their area's name run on: nothing would ask for either again.
    /// ``nearbyListings`` is empty in the meantime, which takes the pins and
    /// lines off the map. The open preview's line and the typed search do not
    /// belong to the tab and are left alone.
    func stopBrowsing() {
        isBrowsing = false
        nearbyTask?.cancel()
        nearbyTask = nil
        // Half an answer is not one to come back to: without its area, the next
        // ``startBrowsing()`` asks again.
        if awaitingOtherHalf {
            awaitingOtherHalf = false
            resultsArea = nil
        }
        wantsFirstRegion = false
        isTooFarOut = false
        // Kept for the rows that are held. An outage still running says so
        // itself on the next search.
        heldNotice = curatedNotice?.keptWithRows
        curatedNotice = nil
        state = .idle
    }

    /// Takes the caption off the *Search this area* pill, because the hiker has
    /// read it. That is not remembered: the next search says its own.
    func dismissCuratedNotice() { curatedNotice = nil }

    /// Refills the nearby list when a block has just emptied it: a page that
    /// was all one author's must not leave the hiker at *No community hikes
    /// here*.
    ///
    /// Only when the block took the last visible row, so the ordinary block
    /// costs nothing. It asks about ``resultsArea`` and not wherever the map is
    /// now, because a block must not replace the list with another area's.
    func refreshAfterBlock() {
        guard isBrowsing, !nearbyResults.isEmpty, nearbyListings.isEmpty else { return }
        guard let resultsArea else { return }
        // Published only: a curated row has no author to block, and Overpass
        // would send back the same trails.
        //
        // Unless the rows are half an answer. This request supersedes the one
        // still out, and would drop the trails that were on their way.
        requestNearby(resultsArea, from: awaitingOtherHalf ? .withCuratedTrails : .publishedOnly)
    }

    /// Takes a hike out of both lists, because it is no longer in the database:
    /// what a takedown runs. Nothing filters such a row when it is read, as a
    /// block does, and its preview would fail to load.
    func forgetTakenDown(_ listing: CommunityListing) {
        nearbyResults.removeAll { $0.id == listing.id }
        matchingResults.removeAll { $0.id == listing.id }
        nearbyOutlines[listing.id] = nil
    }

    // MARK: - Map pins

    /// Where a tapped pin goes. Set by ``OpenHikesView``, which owns the
    /// sheet's navigation path.
    func onOpenListing(_ open: @escaping (CommunityListing) -> Void) {
        openListing = open
    }

    /// Opens a published hike's preview. Called from the map's pins and from a
    /// tap on a line.
    func open(_ listing: CommunityListing) {
        openListing?(listing)
    }

    // MARK: - Requests

    /// Which of the two questions a request is answering.
    private enum Question {
        case nearby
        case title
    }

    /// Asks about `area` because the hiker did. The one door to it, and so
    /// where OpenStreetMap is asked. See ``CommunityNearbyScope``.
    private func search(_ area: CommunitySearchArea) {
        nameArea(area)
        requestNearby(area, from: .withCuratedTrails)
        areaPhotos.search(in: Self.photoArea(of: area, showing: latestRegion))
    }

    /// Asks the transport about `area`, and nothing else: a refill after a
    /// block must not restart the geocode or ask Commons again. The block list
    /// is read here, so that the refill leaves out the author who was just
    /// blocked.
    private func requestNearby(_ area: CommunitySearchArea, from scope: CommunityNearbyScope) {
        let excluded = blockList.blockedIDs
        perform(.nearby, describing: "a nearby search", about: area, from: scope) { transport, firstHalf in
            try await transport.listings(
                near: area,
                limit: CommunityQueryPolicy.resultLimit(for: area),
                excluding: excluded,
                scope: scope,
                firstHalf: firstHalf
            )
        }
    }

    /// Asks for the lines of `listings`, so the map and the rows can draw them:
    /// one request for the page, after its rows are up. See
    /// ``CommunitySchema/Submission/routeOutline``.
    ///
    /// Outlines of listings no longer held are dropped. One that is still held
    /// is kept and not asked for again, or its line would blink off the map for
    /// the length of the request. A request still out for the previous answer
    /// is cancelled, and what it had not brought is asked for again.
    ///
    /// With `keepingHeld`, the merged answer landing over its own first half,
    /// the request still out is kept too, and only the other half's rows are
    /// asked for.
    ///
    /// Failing is silent: the hiker still has the rows and the pins.
    private func requestOutlines(for listings: [CommunityListing], keepingHeld: Bool = false) {
        let held = Set(listings.map(\.id))
        nearbyOutlines = nearbyOutlines.filter { held.contains($0.key) }
        if !keepingHeld {
            outlineTasks.forEach { $0.cancel() }
            outlineTasks = []
            outlinedIDs = Set(nearbyOutlines.keys)
        }
        let unasked = listings.filter { !outlinedIDs.contains($0.id) }
        guard let transport, !unasked.isEmpty else { return }
        outlinedIDs.formUnion(unasked.map(\.id))
        requestsInFlight += 1
        outlineTasks.append(Task { [weak self] in
            defer { self?.requestsInFlight -= 1 }
            do {
                let routes = try await transport.outlines(for: unasked)
                guard !Task.isCancelled, let self else { return }
                if isBrowsing {
                    keepOutlines(of: routes)
                } else {
                    awayRoutes.merge(routes) { _, new in new }
                }
            } catch let error where RequestCancellation.covers(error) {
                return
            } catch {
                // Taken back, so that the merged answer landing over these rows
                // asks for them again. Not once cancelled: a newer answer owns
                // the set by then.
                if !Task.isCancelled { self?.outlinedIDs.subtract(unasked.map(\.id)) }
                Self.logger.error(
                    """
                    Community outlines failed: \
                    \(error.publicLogText, privacy: .public)
                    """
                )
            }
        })
    }

    /// Keeps the lines of the rows still held: a newer answer or a takedown can
    /// land between the request and its reply.
    private func keepOutlines(of routes: [String: [RouteCoordinate]]) {
        let wanted = Set(nearbyResults.map(\.id))
        nearbyOutlines.merge(CommunityOutline.made(of: routes, among: wanted)) { _, new in new }
    }

    /// Asks what the area being searched is called, superseding any earlier
    /// ask.
    ///
    /// The name waits in ``pendingName`` and reaches ``areaName`` only once the
    /// rows are about the same area. Published at once, it would head the old
    /// rows with the new area's name whenever the search fails.
    private func nameArea(_ area: CommunitySearchArea) {
        nameTask?.cancel()
        pendingArea = area
        pendingName = nil
        guard let areaNames else { return }
        nameTask = Task { [weak self] in
            let name = await areaNames.name(for: area)
            guard !Task.isCancelled, let self else { return }
            guard pendingArea == area else { return }
            pendingName = name
            // The rows this names are already up. Otherwise they publish it
            // when they land.
            if resultsArea == area { areaName = name }
        }
    }

    /// Runs one request, superseding whatever the *same question* had in
    /// flight.
    ///
    /// The new task waits for the old one, because cancelling a task does not
    /// stop it, and the older answer could still land last.
    /// - Parameter area: The area a nearby request is about, published together
    ///   with its rows and their name. `nil` for a title search.
    /// - Parameter title: What a title search asked. Its answer is published
    ///   only while it is still what is being asked. `nil` for a nearby search.
    /// - Parameter scope: Which sources a nearby question reaches. `nil` for a
    ///   title search.
    /// - Parameter work: The request, handed the transport and where to put an
    ///   answer's first half if it lands before the rest.
    private func perform(
        _ question: Question,
        describing reason: String,
        about area: CommunitySearchArea? = nil,
        matching title: CommunityTitleRequest? = nil,
        from scope: CommunityNearbyScope? = nil,
        _ work: @escaping @Sendable (
            any CommunityTransporting,
            @escaping @Sendable ([CommunityListing]) async -> Void
        ) async throws -> CommunityNearbyAnswer
    ) {
        guard let transport else { return }
        issuedRequests += 1
        if question == .nearby {
            // What is *drawn* rather than what came back: a list whose every
            // row is blocked shows nothing.
            state = nearbyListings.isEmpty ? .loading : .refreshing
        }
        let previous = task(for: question)
        previous?.cancel()
        requestsInFlight += 1
        let task = Task { [weak self] in
            // Runs on every exit, superseded and cancelled ones included.
            defer { self?.requestsInFlight -= 1 }
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let answer = try await work(transport) { [weak self] rows in
                    await self?.acceptFirstHalf(rows, answering: question, about: area, matching: title)
                }
                guard !Task.isCancelled else { return }
                self?.accept(
                    answer,
                    answering: question,
                    about: area,
                    matching: title,
                    from: scope
                )
            } catch let error where RequestCancellation.covers(error) {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let failure = CommunityFailure(error)
                Self.logger.error(
                    "Community \(reason, privacy: .public) failed: \(failure.localizedDescription, privacy: .public)"
                )
                self?.fail(with: failure, answering: question)
            }
        }
        setTask(task, for: question)
    }
}

// MARK: - Answers landing

extension CommunityBrowser {
    /// Draws the half of an answer that landed first while the other is still
    /// on its way: the published hikes while Overpass is slow, or a downloaded
    /// area's trails while CloudKit has no signal.
    ///
    /// ``state`` stays ``CommunityBrowseState/refreshing``, so the pill keeps
    /// spinning, and ``curatedNotice`` is left for the whole answer.
    private func acceptFirstHalf(
        _ rows: [CommunityListing],
        answering question: Question,
        about area: CommunitySearchArea?,
        matching title: CommunityTitleRequest?
    ) {
        // Refuses a search that was superseded: this runs in the task
        // ``perform(_:describing:about:matching:from:_:)`` started.
        guard !Task.isCancelled else { return }
        guard question == .nearby, let area else {
            if let title, title == requestedTitle { matchingResults = rows }
            return
        }
        nearbyResults = rows
        setResultsArea(area)
        awaitingOtherHalf = true
        requestOutlines(for: rows)
        state = .refreshing
    }

    /// Makes `area` the one the rows are about, under its name if that has
    /// arrived and otherwise none: the geocode publishes it when it lands.
    ///
    /// The area the rows were already about keeps its name, because a refill
    /// after a block asks for none, and ``pendingArea`` can be another by then.
    private func setResultsArea(_ area: CommunitySearchArea?) {
        guard resultsArea != area else { return }
        resultsArea = area
        areaName = area == pendingArea ? pendingName : nil
    }

    /// Publishes an answer: the rows, the area they are about and its name, in
    /// one place so that the three cannot disagree.
    private func accept(
        _ answer: CommunityNearbyAnswer,
        answering question: Question,
        about area: CommunitySearchArea?,
        matching title: CommunityTitleRequest?,
        from scope: CommunityNearbyScope?
    ) {
        let results = answer.listings
        switch question {
        case .nearby:
            // Over its own first half, whose lines are already asked for.
            let extending = awaitingOtherHalf && resultsArea == area
            awaitingOtherHalf = false
            nearbyResults = results
            setResultsArea(area)
            requestOutlines(for: results, keepingHeld: extending)
            // A published-only refill says nothing about OpenStreetMap, and
            // must not take down a caption that still holds.
            if scope == .withCuratedTrails { curatedNotice = answer.curated.notice }
            state = .loaded
        case .title:
            // The words may have been edited since this was asked.
            guard let title, title == requestedTitle else { return }
            matchingResults = results
            // An answer that missed a square is not one to reuse: the same text
            // may ask again, and find what that square holds.
            if case .partial = answer.curated { requestedTitle = nil }
        }
    }

    /// What a failed request leaves behind. The rows already on screen are
    /// kept: they were true when they arrived.
    private func fail(with failure: CommunityFailure, answering question: Question) {
        switch question {
        case .nearby:
            // ``awaitingOtherHalf`` is left alone: if what is on screen was
            // half an answer, it still is.
            state = .failed(failure)
        case .title:
            // Nothing on screen says a title search failed. Forgetting that the
            // words were asked is what lets Return ask them again.
            requestedTitle = nil
        }
    }

    private func task(for question: Question) -> Task<Void, Never>? {
        switch question {
        case .nearby: nearbyTask
        case .title: matchTask
        }
    }

    private func setTask(_ task: Task<Void, Never>?, for question: Question) {
        switch question {
        case .nearby: nearbyTask = task
        case .title: matchTask = task
        }
    }
}

// MARK: - The search field

extension CommunityBrowser {
    /// Invalidates an old response at once, before the quiet period. The field
    /// calls this on every edit, an empty one included, so that clearing never
    /// waits for the replacement task to start.
    func prepareTitleSearch(matching query: String) {
        let normalized = Self.normalizedTitle(query)
        guard normalized != titleQuery else { return }
        titleQuery = normalized
        requestedTitle = nil
        matchTask?.cancel()
        matchTask = nil
        // The matches answered the *previous* words. The nearby list keeps its
        // rows over a new request, because the area they are about is still
        // named above them.
        matchingResults = []
    }

    private static let titleQuietPeriodMilliseconds = 300
    private static let titleQuietPeriod: Duration = .milliseconds(titleQuietPeriodMilliseconds)

    static func normalizedTitle(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Owned by the search field's `.task(id:)`: another edit, or the field
    /// going away, cancels the wait. Return calls `search` directly.
    func searchAfterQuietPeriod(
        matching query: String,
        clock: some Clock<Duration> = ContinuousClock()
    ) async {
        guard !Task.isCancelled, hasTransport else { return }
        prepareTitleSearch(matching: query)
        let normalized = Self.normalizedTitle(query)
        let request = CommunityTitleRequest(title: normalized, area: titleArea)
        guard !normalized.isEmpty, requestedTitle != request else { return }
        do {
            try await clock.sleep(for: Self.titleQuietPeriod)
        } catch { return }
        guard !Task.isCancelled, titleQuery == normalized else { return }
        search(matching: query)
    }

    /// Asks for titles that match, at once, whether or not the tab is up. A
    /// quiet period that expires later makes no second request.
    ///
    /// The same words over the same area reuse the answer, so the sheet can
    /// call this as the field comes back into focus. Over another area they are
    /// another search, because the routes are looked for around the map.
    func search(matching query: String) {
        prepareTitleSearch(matching: query)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Around where the map last came to rest: see
        // ``CommunityQueryPolicy/titleSearchArea(for:)``. Not
        // ``perform(_:describing:about:matching:from:_:)``'s area, which is the
        // one the nearby rows answer.
        let request = CommunityTitleRequest(title: titleQuery, area: titleArea)
        guard !trimmed.isEmpty, requestedTitle != request, hasTransport else { return }
        requestedTitle = request
        // Read here, because the closure is `@Sendable` and runs off this
        // actor. A block made while the request is out is applied when the rows
        // are read.
        let excluded = blockList.blockedIDs
        let area = request.area
        perform(.title, describing: "a title search", matching: request) { transport, firstHalf in
            try await transport.listings(
                matching: trimmed,
                near: area,
                limit: Self.resultLimit,
                excluding: excluded,
                firstHalf: firstHalf
            )
        }
    }

    /// Where a title search asked now would look for routes, or `nil` before
    /// the map has come to rest.
    private var titleArea: CommunitySearchArea? {
        latestRegion.map(CommunityQueryPolicy.titleSearchArea(for:))
    }
}

// MARK: - What the map draws

extension CommunityBrowser {
    /// The lines the map draws: the listed hikes', and the open preview's.
    /// Computed, so that a block takes a hike's line away with its row.
    ///
    /// The previewed hike is drawn from its real route in place of its outline,
    /// last so that it is on top, and also when it is in no nearby answer.
    var routeLines: [CommunityRouteLine] {
        var lines = nearbyListings.compactMap { listing -> CommunityRouteLine? in
            guard listing.id != previewedRoute?.id,
                  let outline = nearbyOutlines[listing.id]?.route,
                  outline.count >= 2
            else { return nil }
            return CommunityRouteLine(
                listing: listing,
                coordinates: outline,
                isPreviewed: false
            )
        }
        if let previewedRoute {
            lines.append(previewedRoute)
        }
        return lines
    }

    /// A listed hike's line as its row draws it, or `nil` until its outline has
    /// arrived and for a row whose line was never asked for.
    ///
    /// Read by the row's own leaf (``CommunityRowMark``), never by the list
    /// that builds the rows.
    func rowSketch(of listingID: String) -> HikeLineSketch? { nearbyOutlines[listingID]?.sketch }

    /// The dot the map stands where the open preview's chart is pointing, and
    /// the hike whose line it stands on. `nil` until both exist: a dot needs a
    /// line under it.
    var previewHighlight: (listing: CommunityListing, coordinate: CLLocationCoordinate2D)? {
        guard let previewedRoute, let coordinate = previewScrub.coordinate else { return nil }
        return (previewedRoute.listing, coordinate)
    }

    // MARK: - The open preview

    /// A published hike's preview is on screen. Called from the screen itself,
    /// before its route has loaded.
    ///
    /// Whatever the last preview had loaded goes here and not only on its
    /// close, which arrives after this and is matched against the new hike.
    /// Otherwise the old line would stay up for good if the new route failed to
    /// load.
    func previewOpened(_ listing: CommunityListing) {
        guard previewedListingID != listing.id else { return }
        previewedListingID = listing.id
        previewedRoute = nil
        // These point at files in the previous screen's directory, which it
        // deletes on its way out.
        photoPins = []
        previewPhotoOpener = nil
        // Or the next hike's first scrub would move this dot onto its line.
        previewScrub.move(to: nil)
    }

    /// The open preview has its route. Ignored for any other preview, such as
    /// one the hiker backed out of before its fetch landed.
    func previewLoaded(_ route: [RouteCoordinate], of listing: CommunityListing) {
        guard previewedListingID == listing.id, route.count >= 2 else { return }
        previewedRoute = CommunityRouteLine(
            listing: listing,
            coordinates: route,
            isPreviewed: true
        )
    }

    /// The open preview's photographs know where they were taken, and the map
    /// stands a pin on each. Apart from ``previewLoaded(_:of:)``, because these
    /// can change while the route does not.
    /// - Parameter onOpen: What a tap on a pin's picture opens, handed the
    ///   photograph's file, or `nil` from a screen with no gallery behind its
    ///   pins.
    func previewPhotosLoaded(
        _ photos: [CommunityPreviewPhoto],
        of listing: CommunityListing,
        onOpen: ((URL) -> Void)?
    ) {
        guard previewedListingID == listing.id else { return }
        photoPins = photos
        previewPhotoOpener = onOpen
    }

    /// Opens the preview's gallery at the photograph a pin was tapped on.
    /// Dropped when the screen has gone, or has no gallery
    /// (``CommunityPhotoReviewView``).
    ///
    /// By file, because a photograph's place in the gallery moves when
    /// contributions land ahead of it.
    func openPreviewPhoto(_ file: URL) {
        previewPhotoOpener?(file)
    }

    /// Asks the map to open a photograph's pin. By file: see
    /// ``CommunityPhotoPinSelection``.
    func selectPhotoPin(_ file: URL) {
        nextPhotoPinSelectionToken += 1
        photoPinSelection = CommunityPhotoPinSelection(
            file: file,
            token: nextPhotoPinSelectionToken
        )
    }

    /// The open preview's elevation chart is pointing at `coordinate`. Matched
    /// on the listing, so that a screen on its way out cannot put a dot on its
    /// replacement's line.
    func previewScrubbed(to coordinate: CLLocationCoordinate2D?, of listing: CommunityListing) {
        guard previewedListingID == listing.id else { return }
        previewScrub.move(to: coordinate)
    }

    /// The preview is gone. Matched on the listing, because a replaced screen
    /// goes away after its replacement appears.
    func previewClosed(_ listing: CommunityListing) {
        guard previewedListingID == listing.id else { return }
        previewedListingID = nil
        previewedRoute = nil
        photoPins = []
        previewPhotoOpener = nil
        previewScrub.move(to: nil)
    }
}
