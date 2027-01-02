//
//  MapCoordinatorTests+AreaSearch.swift
//  OpenHikesTests
//
//  *Search this area* and the caption under it. The words of the caption are
//  ``CuratedTrailNotice``'s and are tested there.
//
//  The pill leaves on a fade, and a second, unanimated pass in the same turn
//  would hide it before a frame of that has drawn. So these ask that it is
//  still in the hierarchy while it goes.
//

import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing
import UIKit

extension MapCoordinatorTests {
    private static let pannedLatitude = 48.03

    /// A browser that has opened the tab and been answered once.
    /// `curatedNotice` is set after that answer, because opening the tab asks
    /// OpenStreetMap too and would caption the pill before the test has tapped
    /// it.
    private func browsingBrowser(
        curatedNotice: CuratedTrailNotice? = nil
    ) async -> CommunityBrowser {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        transport.curatedNotice = curatedNotice
        return browser
    }

    /// What a tap on the pill asks for. The region is settled again first,
    /// because attaching a real `MKMapView` delivers the map's own region, a
    /// continent wide, and leaves the browser too far out to ask. Every test
    /// here that needs an enabled pill does the same.
    private func searchThisArea(_ browser: CommunityBrowser) async {
        browser.regionDidSettle(communityRegion(latitude: Self.pannedLatitude))
        #expect(!browser.isTooFarOut, "precondition: the map can be asked about")
        browser.searchVisibleArea()
        await settleRequests(of: browser)
    }

    @Test("the pill stays in the hierarchy until its fade-out has landed")
    func areaPillFadesOutRatherThanVanishing() async throws {
        let browser = await browsingBrowser()
        let coordinator = MapView.Coordinator()
        let pill = MapAreaSearchView(onTap: { /* never tapped */ }, onDismissNotice: { /* never tapped */ })
        let stage = try MapControlFadeTests.Stage(pill)
        defer { stage.dismiss() }
        coordinator.community = browser
        coordinator.areaSearchControl = pill
        coordinator.observeAreaSearch(browser)

        try #require(!pill.isHidden)
        #expect(pill.alpha == 1)
        #expect(pill.isUserInteractionEnabled)

        // Hold the fade while the browser's change reaches the control. Its
        // completion can otherwise beat the first check on a busy runner.
        pill.layer.speed = 0
        browser.stopBrowsing()
        await settle(until: "the fade-out to start") {
            coordinator.areaSearchControl?.isUserInteractionEnabled == false
        }
        #expect(pill.layer.animationKeys()?.isEmpty == false)
        #expect(
            !pill.isHidden,
            "hiding the pill in the same turn leaves the fade nothing to fade"
        )

        pill.layer.speed = 1
        await settle(until: "the fade-out to land") { pill.isHidden }
        #expect(pill.alpha == 0)
    }

    @Test("a pill withdrawn for a callout is hidden, and comes back when the callout closes")
    func areaPillIsHiddenForACallout() async throws {
        let browser = await browsingBrowser()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(base: .system(.standard), community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        try #require(!pill.isHidden, "precondition: the tab has its pill up")

        coordinator.withdrawAreaSearchForCallout(open: true)
        #expect(!coordinator.isAreaSearchOffered)
        await settle(until: "the withdrawn pill to be hidden") { pill.isHidden }

        coordinator.withdrawAreaSearchForCallout(open: false)
        #expect(!pill.isHidden)
        #expect(pill.alpha == 1)
        #expect(pill.isUserInteractionEnabled)
    }

    @Test("a search that has answered leaves the pill where it is")
    func areaPillOutlivesItsAnswer() async throws {
        let browser = await browsingBrowser()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)

        browser.regionDidSettle(communityRegion(latitude: Self.pannedLatitude))
        #expect(!browser.isTooFarOut, "precondition: the map can be asked about")
        browser.searchVisibleArea()
        await settle(until: "the answer to land") { browser.requestsInFlight == 0 }
        // The pill catches up an observation hop later.
        await settle(until: "the pill to answer again") {
            pill.isEnabled && !pill.isSearching
        }

        #expect(browser.issuedRequests == 2, "precondition: the tap asked")
        #expect(!pill.isHidden, "an answered area is still an area worth asking about again")
        #expect(pill.isUserInteractionEnabled)
    }

    @Test("a rate-limited search captions the pill and leaves it answering")
    func aRateLimitedSearchCaptionsThePill() async throws {
        let browser = await browsingBrowser(curatedNotice: .outage(.rateLimited(retryAfter: 60)))
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        #expect(pill.notice == nil, "nothing has been refused yet")

        await searchThisArea(browser)

        await settle(until: "the caption to reach the pill") { pill.notice != nil }
        #expect(
            pill.isEnabled,
            "the published half is still askable, so the one control this tab has still works"
        )
        #expect(!pill.isHidden)
    }

    @Test("an empty area captions the pill and leaves it answering")
    func anEmptyAreaCaptionsThePill() async throws {
        let browser = await browsingBrowser(curatedNotice: .noTrailsHere)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        #expect(pill.notice == nil, "nothing has been searched for yet")

        await searchThisArea(browser)

        await settle(until: "the caption to reach the pill") {
            pill.notice == CuratedTrailNotice.noTrailsHere.caption
        }
        #expect(pill.isEnabled, "somewhere else is the answer, and the pill is how to ask")
        #expect(!pill.isHidden)
    }

    /// The transport holds its answer until the test lets it go, or the state
    /// would be over before it could be seen.
    @Test("the pill spins and stops answering while a search is out")
    func aSearchInFlightSpinsThePill() async throws {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        let held = TestGate()
        defer { held.open() }
        let maker = TrailDraftController(placeSource: AreaRecordingSource())
        maker.setHostScreenPresent(true)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser, trailMaker: maker), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        let button = try #require(areaSearchButton(in: pill, .community))
        #expect(!pill.isSearching, "nothing has been asked yet")

        transport.beforeListingsReturn = { await held.wait() }
        browser.regionDidSettle(communityRegion(latitude: Self.pannedLatitude))
        #expect(!browser.isTooFarOut, "precondition: the map can be asked about")
        browser.searchVisibleArea()

        await settle(until: "the pill to start spinning") { pill.isSearching }
        #expect(
            !pill.isEnabled,
            "a second tap cannot answer sooner, only queue another Overpass pass"
        )

        #expect(button.accessibilityValue != nil)
        maker.setEditing(true)
        await settle(until: "the maker to replace the pending Community search") { pill.identifiers == .trailPoints }
        #expect(!pill.isSearching)
        #expect(button.accessibilityValue == nil)
        maker.setEditing(false)
        await settle(until: "the Community spinner to return") { pill.isSearching }
        #expect(!pill.isEnabled)

        held.open()
        await settle(until: "the pill to stop spinning") { !pill.isSearching }
        #expect(pill.isEnabled)
    }

    @Test("each search that ends in a caption is spoken once, and the caption coming back is not")
    func aCaptionedAnswerIsSpoken() async throws {
        // The one caption that comes back with the tab.
        let browser = await browsingBrowser(curatedNotice: .incomplete(.unavailable))
        let coordinator = MapView.Coordinator()
        var spoken: [String] = []
        coordinator.announce = { spoken.append($0) }
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        let caption = CuratedTrailNotice.incomplete(.unavailable).caption.text
        #expect(spoken.isEmpty, "nothing has been searched for yet")

        await searchThisArea(browser)
        await settle(until: "the answer to be spoken") { spoken == [caption] }
        await searchThisArea(browser)
        await settle(until: "the same answer to be spoken again") { spoken == [caption, caption] }

        browser.stopBrowsing()
        await settle(until: "the caption to be withdrawn") { pill.notice == nil }
        browser.startBrowsing()
        await settle(until: "the caption to return") { pill.notice != nil }
        #expect(spoken == [caption, caption])
    }

    @Test("a search that failed does not speak the caption an earlier one left")
    func aFailedSearchSpeaksNoOldCaption() async throws {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        transport.curatedNotice = .noTrailsHere
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        let coordinator = MapView.Coordinator()
        var spoken: [String] = []
        coordinator.announce = { spoken.append($0) }
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        try #require(pill.notice != nil, "precondition: the earlier caption is up")

        let held = TestGate()
        defer { held.open() }
        transport.beforeListingsReturn = { await held.wait() }
        transport.listingsResult = .failure(.unreachable)
        browser.regionDidSettle(communityRegion(latitude: Self.pannedLatitude))
        browser.searchVisibleArea()
        await settle(until: "the pill to start spinning") { pill.isSearching }
        held.open()
        await settle(until: "the pill to stop spinning") { !pill.isSearching }

        #expect(pill.notice != nil)
        #expect(spoken.isEmpty)
    }

    @Test("leaving the tab takes the caption with the pill")
    func leavingTheTabClearsTheCaption() async throws {
        let browser = await browsingBrowser(curatedNotice: .outage(.unavailable))
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        await searchThisArea(browser)
        await settle(until: "the caption to reach the pill") { pill.notice != nil }

        browser.stopBrowsing()

        await settle(until: "the caption to be withdrawn") { pill.notice == nil }
    }

    @Test("above the ceiling the pill stays up and stops answering")
    func areaPillDimsAboveTheCeiling() async throws {
        let browser = await browsingBrowser()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)

        browser.regionDidSettle(communityRegion(spanMeters: 2_000_000))
        await settle(until: "the pill to be disabled") { !pill.isEnabled }
        #expect(!pill.isHidden, "the footer explains a dimmed pill, not a missing one")

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        await settle(until: "the pill to answer again") { pill.isEnabled }
    }

    @Test("A press started on Community cannot search or dismiss a caption on the next screen")
    func areaSearchPressBelongsToItsScreen() throws {
        var searches = 0
        var dismissals = 0
        let pill = MapAreaSearchView(onTap: { searches += 1 }, onDismissNotice: { dismissals += 1 })
        pill.identifiers = .community
        pill.notice = CuratedTrailNotice.noTrailsHere.caption
        let search = try #require(areaSearchButton(in: pill, .community))
        let dismissID = MapAreaSearchView.Identifiers.community.dismiss
        let dismiss = try #require(areaSearchElement(in: pill, id: dismissID) as? UIControl)

        search.sendActions(for: .touchDown)
        dismiss.sendActions(for: .touchDown)
        pill.identifiers = .trailPoints
        pill.notice = TrailPointNotice.nothingHere.caption
        search.sendActions(for: .primaryActionTriggered)
        dismiss.sendActions(for: .primaryActionTriggered)
        #expect(searches == 0)
        #expect(dismissals == 0)

        // A new press and an activation without touch both work.
        search.sendActions(for: .touchDown)
        search.sendActions(for: .primaryActionTriggered)
        dismiss.sendActions(for: .touchDown)
        dismiss.sendActions(for: .touchCancel)
        pill.identifiers = .placesAround
        dismiss.sendActions(for: .primaryActionTriggered)
        #expect(searches == 1)
        #expect(dismissals == 1)
    }

    /// The caption, its dismiss button and the search button keep their
    /// identity even as their accessibility identifiers change.
    @Test("Switching screens replaces the caption and directs both buttons to the visible search")
    func areaSearchFollowsTheScreen() async throws {
        let browser = await browsingBrowser(curatedNotice: .noTrailsHere)
        let maker = TrailDraftController(placeSource: AreaRecordingSource())
        maker.setHostScreenPresent(true)
        let around = TrailPlacesAround(finder: TrailPointFinder(source: AreaRecordingSource()))
        let coordinator = MapView.Coordinator()
        let view = mapView(community: browser, trailMaker: maker, placePins: TrailPlacePinController(around: around))
        let map = searchedMap(view, coordinator)
        defer { detach(map) }
        coordinator.mapView(map, regionDidChangeAnimated: false)
        let pill = try #require(coordinator.areaSearchControl)
        let ids = MapAreaSearchView.Identifiers.community
        let search = try #require(areaSearchButton(in: pill, ids))
        let caption = try #require(areaSearchElement(in: pill, id: ids.notice) as? UILabel)
        let dismiss = try #require(areaSearchElement(in: pill, id: ids.dismiss) as? UIControl)
        await searchThisArea(browser)
        let original = CuratedTrailNotice.noTrailsHere.caption
        await settle(until: "the Community caption") { pill.notice == original }

        around.finder.search(along: [], avoiding: [])
        await settle(until: "the places screen to hold an answer") { around.finder.notice == .nothingHere }
        let token = around.attach(TrailPlacesAround.Handlers(
            select: { _ in /* no pins */ },
            searchArea: { around.finder.search(along: [], avoiding: []) },
            dropPin: { _ in /* no pins */ }
        ))
        defer { around.detach(token: token) }
        await settle(until: "the places screen to claim the search") { pill.identifiers == .placesAround }
        #expect(pill.notice == TrailPointNotice.nothingHere.caption)
        #expect(!coordinator.isAreaSearchOffered)
        dismiss.sendActions(for: .primaryActionTriggered)
        await settle(until: "the first places caption to clear") { caption.text == nil }
        try await checkPlaceSearch(.placesAround, search: search, caption: caption, dismiss: dismiss, on: around.finder)
        #expect(browser.curatedNotice == .noTrailsHere)

        maker.setEditing(true)
        await settle(until: "the maker to claim the search") { pill.identifiers == .trailPoints }
        try await checkPlaceSearch(.trailPoints, search: search, caption: caption, dismiss: dismiss, on: maker.finder)
        #expect(browser.curatedNotice == .noTrailsHere)
        #expect(!coordinator.isAreaSearchOffered)

        maker.setEditing(false)
        around.detach(token: token)
        await settle(until: "the Community caption to return") { pill.notice == original }
        #expect(coordinator.isAreaSearchOffered)
        #expect(search.accessibilityIdentifier == ids.button)
        #expect(dismiss.accessibilityIdentifier == ids.dismiss)
        #expect(caption.accessibilityIdentifier == ids.notice)
        #expect(caption.text == original.text)
        dismiss.sendActions(for: .primaryActionTriggered)
        #expect(browser.curatedNotice == nil)
    }

    private func checkPlaceSearch(
        _ ids: MapAreaSearchView.Identifiers,
        search: UIControl,
        caption: UILabel,
        dismiss: UIControl,
        on finder: TrailPointFinder
    ) async throws {
        #expect(search.accessibilityIdentifier == ids.button)
        #expect(caption.accessibilityIdentifier == ids.notice)
        #expect(dismiss.accessibilityIdentifier == ids.dismiss)
        try #require(search.isEnabled)
        search.sendActions(for: .primaryActionTriggered)
        await settle(until: "the place search's answer") { caption.text == TrailPointNotice.nothingHere.caption.text }
        #expect(finder.notice == .nothingHere)
        dismiss.sendActions(for: .primaryActionTriggered)
        #expect(finder.notice == nil)
        await settle(until: "the dismissed caption to clear") { caption.text == nil }
    }

    @Test("An active places screen with no kinds selected still blocks the Community search and tip")
    func placesOwnTheSearchEvenWhenEmpty() async throws {
        let browser = await browsingBrowser()
        let around = TrailPlacesAround(finder: TrailPointFinder(source: AreaRecordingSource()))
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser, placePins: TrailPlacePinController(around: around)), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        let token = around.attach(TrailPlacesAround.Handlers(
            select: { _ in /* no pins */ },
            searchArea: { Issue.record("No places are shown") },
            dropPin: { _ in /* no pins */ }
        ))
        defer { around.detach(token: token) }
        await settle(until: "the places screen to take over") { pill.identifiers == .placesAround }
        let filter = around.finder.filter
        for kind in filter.shown { filter.setShows(false, kind) }
        await settle(until: "the last switch to withdraw the pill") { pill.isHidden }
        #expect(!coordinator.isAreaSearchOffered)
        #expect(!pill.isUserInteractionEnabled)
        filter.setShows(true, .water)
        await settle(until: "the pill to return") { pill.identifiers == .placesAround }
        #expect(!pill.isHidden)
    }
}
