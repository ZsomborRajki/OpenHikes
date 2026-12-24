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
import Testing

extension MapCoordinatorTests {
    private static let pannedLatitude = 48.03

    /// A browser that has opened the tab and been answered once.
    /// `curatedOutcome` is set after that answer, because opening the tab asks
    /// OpenStreetMap too and would caption the pill before the test has tapped
    /// it.
    private func browsingBrowser(
        curatedOutcome: CuratedTrailOutcome = .trails(1)
    ) async -> CommunityBrowser {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        transport.curatedOutcome = curatedOutcome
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
        #if os(iOS)
        let browser = await browsingBrowser()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)

        await settle(until: "the pill to be raised") { !pill.isHidden }
        #expect(pill.alpha == 1)
        #expect(pill.isUserInteractionEnabled)

        // Interaction goes at once, because the map underneath is being
        // panned. The view stays until the animation is done with it.
        browser.stopBrowsing()
        await settle(until: "the fade-out to start") { !pill.isUserInteractionEnabled }
        #expect(
            !pill.isHidden,
            "hiding the pill in the same turn leaves the fade nothing to fade"
        )

        await settle(until: "the fade-out to land") { pill.isHidden }
        #expect(pill.alpha == 0)
        #endif
    }

    @Test("a pill withdrawn for a callout is hidden, and comes back when the callout closes")
    func areaPillIsHiddenForACallout() async throws {
        #if os(iOS)
        let browser = await browsingBrowser()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(base: .system(.standard), community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        try #require(!pill.isHidden, "precondition: the tab has its pill up")

        coordinator.withdrawAreaSearchForCallout(open: true)
        await settle(until: "the withdrawn pill to be hidden") { pill.isHidden }

        coordinator.withdrawAreaSearchForCallout(open: false)
        #expect(!pill.isHidden)
        #expect(pill.alpha == 1)
        #expect(pill.isUserInteractionEnabled)
        #endif
    }

    @Test("a search that has answered leaves the pill where it is")
    func areaPillOutlivesItsAnswer() async throws {
        #if os(iOS)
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
        #endif
    }

    @Test("a rate-limited search captions the pill and leaves it answering")
    func aRateLimitedSearchCaptionsThePill() async throws {
        #if os(iOS)
        let browser = await browsingBrowser(curatedOutcome: .outage(.rateLimited(retryAfter: 60)))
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
        #endif
    }

    @Test("an empty area captions the pill and leaves it answering")
    func anEmptyAreaCaptionsThePill() async throws {
        #if os(iOS)
        let browser = await browsingBrowser(curatedOutcome: .trails(0))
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
        #endif
    }

    /// The transport holds its answer until the test lets it go, or the state
    /// would be over before it could be seen.
    @Test("the pill spins and stops answering while a search is out")
    func aSearchInFlightSpinsThePill() async throws {
        #if os(iOS)
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([])
        let held = AsyncGate()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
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

        await held.open()
        await settle(until: "the pill to stop spinning") { !pill.isSearching }
        #expect(pill.isEnabled)
        #endif
    }

    @Test("leaving the tab takes the caption with the pill")
    func leavingTheTabClearsTheCaption() async throws {
        #if os(iOS)
        let browser = await browsingBrowser(curatedOutcome: .outage(.unavailable))
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(community: browser), coordinator)
        defer { detach(map) }
        let pill = try #require(coordinator.areaSearchControl)
        await searchThisArea(browser)
        await settle(until: "the caption to reach the pill") { pill.notice != nil }

        browser.stopBrowsing()

        await settle(until: "the caption to be withdrawn") { pill.notice == nil }
        #endif
    }

    @Test("above the ceiling the pill stays up and stops answering")
    func areaPillDimsAboveTheCeiling() async throws {
        #if os(iOS)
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
        #endif
    }
}
