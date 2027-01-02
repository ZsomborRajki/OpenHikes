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
//  What a typed name found is ``CommunityTitleSearch``'s, and what the map
//  draws for the open preview ``CommunityMapPreview``'s. The browser holds the
//  one of each there is, for as long as the launch lasts.
//
//  Blocked authors are taken out where the rows are read, so a block shows at
//  once and undoing one needs no request.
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
    /// A request is in flight, or opening the tab is still waiting for a region
    /// to ask about. Rows that are already on screen stay there.
    case searching
    /// Nothing is in flight. While the tab is open, an empty list then means
    /// that there is nothing near there, or, with
    /// ``CommunityBrowser/isTooFarOut``, that nothing was asked.
    case settled
}

@MainActor
@Observable
final class CommunityBrowser {
    @ObservationIgnored private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "Community"
    )

    /// The hikes found by the name typed in the search field. The *Community*
    /// tab puts nothing in it and takes nothing out.
    let titleSearch: CommunityTitleSearch
    /// What the map draws for the open preview, which is up over the list and
    /// over the review screens alike.
    let preview = CommunityMapPreview()

    /// What the *Community* tab's list draws: the answer to the last nearby
    /// question, with blocked authors taken out.
    ///
    /// Empty while the tab is away, over rows that are still held: the map
    /// observes this and has no other signal to take the pins and lines down.
    var nearbyListings: [CommunityListing] {
        isBrowsing ? blockList.excludingBlocked(nearbyResults) : []
    }

    /// The answer as it came back, blocked authors included.
    private var nearbyResults: [CommunityListing] = []

    /// Each nearby listing's thinned route, by listing. Beside the rows and not
    /// in them, because a published hike's arrives in a request of its own that
    /// can fail alone.
    private var nearbyOutlines: [String: CommunityOutline] = [:]
    /// Routes that landed while the tab was away, for ``startBrowsing()`` to
    /// draw. Not observed, because a search result's row reads
    /// ``nearbyOutlines`` with the tab away too.
    @ObservationIgnored private var awayRoutes: [String: [RouteCoordinate]] = [:]

    /// How the nearby request is getting on.
    private(set) var state: CommunityBrowseState = .settled
    /// Whether a nearby answer is on its way, either half of it: it stays true
    /// over the half that landed first. The published hikes' lines are not
    /// counted, because the rows and pins are already up by then.
    var isSearching: Bool { state == .searching }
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
    @ObservationIgnored private let transport: (any CommunityReading)?
    /// `nil` for a launch that must not reach the network. See
    /// ``CommunityAreaNaming``.
    @ObservationIgnored private let areaNames: (any CommunityAreaNaming)?
    /// The hiker's own block list. The reference never changes, so it is not
    /// observed. What a body reading ``nearbyListings`` tracks is the list's
    /// own state, which is how a block made on a pushed screen redraws the rows
    /// under it.
    @ObservationIgnored let blockList: CommunityBlockList
    @ObservationIgnored private var nearbyTask: Task<Void, Never>?
    /// What the nearby request that is out asks for, or `nil` with none out.
    @ObservationIgnored private var nearbyQuestion: (area: CommunitySearchArea, scope: CommunityNearbyScope)?
    @ObservationIgnored private var nameTask: Task<Void, Never>?
    /// The outline fetch for the published hikes the nearby list holds. Apart
    /// from the nearby task, so that the lines never delay the rows.
    @ObservationIgnored private var outlineTask: Task<Void, Never>?
    /// The listings with a line, landed or in flight. See
    /// ``drawOutlines(of:keepingHeld:)``.
    @ObservationIgnored private var outlinedIDs: Set<String> = []
    /// Whether the rows on screen are the first half of a nearby answer whose
    /// other half has not landed. They have a ``resultsArea``, and must not be
    /// mistaken for the whole answer by ``startBrowsing()`` or
    /// ``refreshAfterBlock()``.
    @ObservationIgnored private var awaitingOtherHalf = false
    /// Where a tapped map pin goes. Set by ``OpenHikesView``, which owns the
    /// sheet's navigation path.
    @ObservationIgnored var openListing: ((CommunityListing) -> Void)?
    /// And a tapped photo pin.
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
        transport: (any CommunityReading)?,
        blockList: CommunityBlockList,
        areaNames: (any CommunityAreaNaming)? = nil,
        areaPhotos: CommunityCommonsPhotos? = nil
    ) {
        self.transport = transport
        self.blockList = blockList
        self.areaNames = areaNames
        self.areaPhotos = areaPhotos ?? CommunityCommonsPhotos()
        titleSearch = CommunityTitleSearch(transport: transport, blockList: blockList)
    }

    /// Nearby requests that reached the transport: what proves that a pan makes
    /// none.
    @ObservationIgnored private(set) var issuedRequests = 0

    /// Requests that have not landed yet, the outline fetches included, which
    /// ``state`` says nothing of. What a suite waits on, beside
    /// ``titleSearch``'s own.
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
        titleSearch.region = region
        guard isBrowsing else { return }
        let area = CommunityQueryPolicy.searchArea(for: region)
        isTooFarOut = area == nil
        guard wantsFirstRegion else { return }
        guard let area else {
            // Nothing is asked until the hiker zooms in, so the spinner comes
            // down. The request is still owed.
            state = .settled
            return
        }
        wantsFirstRegion = false
        search(area)
    }

    /// Asks about the area the map is showing: what *Search this area* and *Try
    /// Again* run. Above the zoom ceiling it asks nothing.
    func searchVisibleArea() {
        // A second search cannot arrive sooner, because
        // ``requestNearby(_:from:)`` waits for the one it supersedes. It would
        // only spend another Overpass request.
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
        if resultsArea != nil, !awaitingOtherHalf {
            // Not `nearbyResults.isEmpty`: an area with no hikes in it is an
            // answer too. Half of one is not, and is asked for again.
            curatedNotice = heldNotice
        } else {
            // The tap still asks, however long the map takes to report a region
            // narrow enough. Left to the pill, the area would sit under *No
            // community hikes here* with nobody having looked.
            wantsFirstRegion = true
            if latestRegion == nil { state = .searching }
        }
        if let latestRegion { regionDidSettle(latestRegion) }
    }

    /// Puts the community list away: what leaving the tab runs.
    ///
    /// The rows, their outlines and the area they answer stay, so that coming
    /// back costs no request. So the requests still out for the rows' lines and
    /// their area's name run on: nothing would ask for either again.
    /// ``nearbyListings`` is empty in the meantime, which takes the pins and
    /// lines off the map. ``preview`` and ``titleSearch`` do not belong to the
    /// tab and are left alone.
    func stopBrowsing() {
        isBrowsing = false
        nearbyTask?.cancel()
        nearbyTask = nil
        nearbyQuestion = nil
        wantsFirstRegion = false
        isTooFarOut = false
        // Kept for the rows that are held. An outage still running says so
        // itself on the next search.
        heldNotice = curatedNotice?.keptWithRows
        curatedNotice = nil
        state = .settled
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
    /// now, because a block must not replace the list with another area's. But a
    /// search that is out is asked again in its place, without the author:
    /// this request supersedes it, and the hiker would have to search twice.
    func refreshAfterBlock() {
        guard isBrowsing, !nearbyResults.isEmpty, nearbyListings.isEmpty else { return }
        // Nor while opening the tab still owes a search, which fills the list.
        guard let resultsArea, !wantsFirstRegion else { return }
        if let nearbyQuestion {
            requestNearby(nearbyQuestion.area, from: nearbyQuestion.scope)
            return
        }
        // Published only: a curated row has no author to block, and Overpass
        // would send back the same trails.
        //
        // Unless the rows are half an answer, whose other half failed to come.
        requestNearby(resultsArea, from: awaitingOtherHalf ? .withCuratedTrails : .publishedOnly)
    }

    /// Takes a hike out of both lists, because it is no longer in the database:
    /// what a takedown runs. Nothing filters such a row when it is read, as a
    /// block does, and its preview would fail to load.
    func forgetTakenDown(_ listing: CommunityListing) {
        nearbyResults.removeAll { $0.id == listing.id }
        titleSearch.forgetTakenDown(listing)
        nearbyOutlines[listing.id] = nil
    }

    // MARK: - Map pins

    /// Opens a published hike's preview. Called from the map's pins and from a
    /// tap on a line.
    func open(_ listing: CommunityListing) {
        openListing?(listing)
    }

    // MARK: - Requests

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
    ///
    /// Supersedes the request that is out, and waits for it: cancelling a task
    /// does not stop it, and the older answer could still land last.
    private func requestNearby(_ area: CommunitySearchArea, from scope: CommunityNearbyScope) {
        guard let transport else { return }
        let excluded = blockList.blockedIDs
        issuedRequests += 1
        state = .searching
        nearbyQuestion = (area, scope)
        let previous = nearbyTask
        previous?.cancel()
        requestsInFlight += 1
        nearbyTask = Task { [weak self] in
            // Runs on every exit, superseded and cancelled ones included.
            defer {
                self?.requestsInFlight -= 1
                // Cancelled, it was superseded or put away, and the question is
                // another's.
                if !Task.isCancelled { self?.nearbyQuestion = nil }
            }
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let answer = try await transport.listings(
                    near: area,
                    limit: CommunityQueryPolicy.resultLimit(for: area),
                    excluding: excluded,
                    scope: scope,
                    firstHalf: { [weak self] half in await self?.acceptFirstHalf(half, about: area) }
                )
                guard !Task.isCancelled else { return }
                self?.accept(answer, about: area, from: scope)
            } catch let error where RequestCancellation.covers(error) {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let failure = CommunityFailure(error)
                Self.logger.error(
                    "Community nearby search failed: \(failure.localizedDescription, privacy: .public)"
                )
                // The rows already on screen are kept: they were true when they
                // arrived. ``awaitingOtherHalf`` is left alone: if they were
                // half an answer, they still are.
                self?.state = .failed(failure)
            }
        }
    }

    /// Has the map and the rows draw the lines `answer` brought, its curated
    /// routes', and asks for its published hikes': one request for the page,
    /// after its rows are up. See ``CommunitySchema/Submission/routeOutline``.
    ///
    /// Outlines of listings no longer held are dropped. One that is still held
    /// is kept and not asked for again, or its line would blink off the map for
    /// the length of the request. A request still out for the previous answer
    /// is cancelled, and what it had not brought is asked for again.
    ///
    /// With `keepingHeld`, the merged answer landing over its own first half,
    /// the request still out is kept too, and only published hikes it does not
    /// cover are asked for: the other half's, or all of them once it failed.
    ///
    /// Failing is silent: the hiker still has the rows and the pins.
    private func drawOutlines(of answer: CommunityNearbyAnswer, keepingHeld: Bool = false) {
        let listed = Set(answer.listings.map(\.id))
        let held = nearbyOutlines.filter { listed.contains($0.key) }
        let brought = CommunityOutline.made(of: answer.outlines, among: listed.subtracting(held.keys))
        nearbyOutlines = held.merging(brought) { held, _ in held }
        if !keepingHeld {
            outlineTask?.cancel()
            outlineTask = nil
            outlinedIDs = Set(held.keys)
        }
        let unasked = answer.listings.filter { !$0.isCurated && !outlinedIDs.contains($0.id) }
        guard let transport, !unasked.isEmpty else { return }
        outlinedIDs.formUnion(unasked.map(\.id))
        requestsInFlight += 1
        outlineTask = Task { [weak self] in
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
        }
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
            // when they land. A failure leaves them the name they may have.
            if resultsArea == area, let name { areaName = name }
        }
    }
}

// MARK: - Answers landing

extension CommunityBrowser {
    /// Draws the half of an answer that landed first while the other is still
    /// on its way: the published hikes while Overpass is slow, or a downloaded
    /// area's trails while CloudKit has no signal.
    ///
    /// ``state`` stays ``CommunityBrowseState/searching``, so the pill keeps
    /// spinning, and ``curatedNotice`` is left for the whole answer.
    private func acceptFirstHalf(_ half: CommunityNearbyAnswer, about area: CommunitySearchArea) {
        // Refuses a search that was superseded: this runs in the task
        // ``requestNearby(_:from:)`` started.
        guard !Task.isCancelled else { return }
        nearbyResults = half.listings
        setResultsArea(area)
        awaitingOtherHalf = true
        drawOutlines(of: half)
    }

    /// Makes `area` the one the rows are about, under its name if that has
    /// arrived and otherwise none: the geocode publishes it when it lands.
    ///
    /// The area the rows were already about keeps its name, because a refill
    /// after a block asks for none, and ``pendingArea`` can be another by then.
    private func setResultsArea(_ area: CommunitySearchArea) {
        guard resultsArea != area else { return }
        resultsArea = area
        areaName = area == pendingArea ? pendingName : nil
    }

    /// Publishes an answer: the rows, the area they are about and its name, in
    /// one place so that the three cannot disagree.
    private func accept(
        _ answer: CommunityNearbyAnswer,
        about area: CommunitySearchArea,
        from scope: CommunityNearbyScope
    ) {
        // Over its own first half, whose lines are drawn or already asked for.
        let extending = awaitingOtherHalf && resultsArea == area
        awaitingOtherHalf = false
        nearbyResults = answer.listings
        setResultsArea(area)
        drawOutlines(of: answer, keepingHeld: extending)
        // A published-only refill says nothing about OpenStreetMap, and must
        // not take down a caption that still holds.
        if scope == .withCuratedTrails { curatedNotice = answer.curatedNotice }
        state = .settled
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
        let previewed = preview.route
        var lines = nearbyListings.compactMap { listing -> CommunityRouteLine? in
            guard listing.id != previewed?.id,
                  let outline = nearbyOutlines[listing.id]?.route,
                  outline.count >= 2
            else { return nil }
            return CommunityRouteLine(
                listing: listing,
                coordinates: outline,
                isPreviewed: false
            )
        }
        if let previewed {
            lines.append(previewed)
        }
        return lines
    }

    /// A listed hike's line as its row draws it, or `nil` until its outline has
    /// arrived and for a row whose line was never asked for.
    ///
    /// Read by the row's own leaf (``CommunityRowMark``), never by the list
    /// that builds the rows.
    func rowSketch(of listingID: String) -> HikeLineSketch? { nearbyOutlines[listingID]?.sketch }
}
