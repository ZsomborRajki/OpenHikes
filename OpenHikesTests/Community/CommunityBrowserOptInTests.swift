//
//  CommunityBrowserOptInTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing

/// Turning the community list on, and the states the tab can be left in
/// before anything has answered.
///
/// Its own suite rather than more of `CommunityBrowserTests`: that one is
/// about the map driving the query once browsing is on, and one file holds
/// one `@Suite`. What is here is the single request nobody confirms twice —
/// selecting the *Community* tab — and the awkward case that follows it,
/// where the map has not said where it is yet and the answer has to wait for
/// a region that may turn out to be one there is nothing to ask about.
@MainActor
@Suite("Community browser opt-in")
struct CommunityBrowserOptInTests {
    private static func region(
        latitude: Double = 47.63,
        longitude: Double = 12.86,
        spanMeters: Double = 20_000
    ) -> MKCoordinateRegion {
        let degrees = spanMeters / 111_320
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            span: MKCoordinateSpan(latitudeDelta: degrees, longitudeDelta: degrees)
        )
    }

    /// The one request nobody confirms twice: the tap that opts in is itself
    /// the confirmation.
    @Test("opting in asks about where the map already is")
    func optingInAsksAboutTheCurrentRegion() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub()])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.nearbyListings.count == 1)
        #expect(browser.state == .loaded)
    }

    /// A sheet can be opened before the map has ever reported a region, and
    /// the tap that opts in is still the confirmation — so the first region to
    /// arrive is asked about rather than offered, or the hiker is left with a
    /// spinner beside a button asking them to opt in again.
    @Test("opting in before the map has settled asks about the first region")
    func optingInBeforeTheFirstRegionAsks() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.startBrowsing()
        #expect(browser.state == .loading)

        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.areaPrompt == .settled)
        #expect(browser.state == .loaded)
    }

    /// And only the first: once it has been asked, the map is back to offering.
    @Test("the region after that one is offered, not asked")
    func onlyTheFirstRegionIsAsked() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.startBrowsing()
        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        browser.regionDidSettle(Self.region(latitude: 48.03))
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.areaPrompt == .search)
    }

    /// The deferred opt-in's first region can be one there is nothing to ask
    /// about, and then the spinner it put up has nothing behind it.
    ///
    /// ``CommunityBrowser/startBrowsing()`` settles the state itself when the
    /// map has already reported a region above the ceiling; this is the same
    /// intention arriving a moment later, and it has to reach the same place.
    /// A `.loading` with no request in flight is drawn as a header spinner
    /// that never stops, beside a list saying *Zoom in to look here*.
    @Test("a deferred opt-in above the ceiling stops loading")
    func deferredOptInAboveTheCeilingSettles() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.startBrowsing()
        #expect(browser.state == .loading)

        browser.regionDidSettle(Self.region(spanMeters: 2_000_000))
        await settleRequests(of: browser)

        #expect(browser.areaPrompt == .zoomIn)
        #expect(browser.state == .loaded)
        #expect(transport.recording.nearbyRequests.isEmpty)
    }

    /// And the opt-in is not spent by that, which is the half a narrower fix
    /// would lose: the tap is still the confirmation, so the first region that
    /// clears the ceiling is asked about rather than offered.
    @Test("a deferred opt-in survives a region it could not ask about")
    func deferredOptInOutlastsTheCeiling() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.startBrowsing()
        browser.regionDidSettle(Self.region(spanMeters: 2_000_000))
        await settleRequests(of: browser)

        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.areaPrompt == .settled)
        #expect(browser.state == .loaded)
    }

    // MARK: - Opened over a map that is already too wide

    /// A region past the ceiling, where the tab says *Zoom in to look here*.
    private static var tooWide: MKCoordinateRegion { region(spanMeters: 2_000_000) }

    /// A browser whose tab was opened over ``tooWide``, with nothing asked.
    private static func openedZoomedOut(over transport: StubCommunityTransport) -> CommunityBrowser {
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(tooWide)
        browser.startBrowsing()
        return browser
    }

    /// The same intention as the deferred opt-in. Offered rather than asked,
    /// the area would be described as having no hikes by a list that never
    /// looked, so what the empty row reads is checked at each step.
    @Test("opting in while zoomed out asks about the first region narrow enough")
    func optingInZoomedOutAsksOnZoomingIn() async {
        let transport = StubCommunityTransport()
        let browser = Self.openedZoomedOut(over: transport)
        #expect(browser.areaPrompt == .zoomIn)
        #expect(browser.state == .loaded)

        browser.regionDidSettle(Self.region())
        #expect(browser.areaPrompt == .settled)
        #expect(browser.state == .loading)
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.areaPrompt == .settled)
        #expect(browser.state == .loaded)
    }

    /// One search for one tap, whatever the map does afterwards, and the
    /// pill's own tap reports the region before it asks.
    @Test("zooming out and in again after that asks nothing")
    func secondZoomAsksNothing() async {
        let transport = StubCommunityTransport()
        let browser = Self.openedZoomedOut(over: transport)
        browser.regionDidSettle(Self.region())
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        browser.regionDidSettle(Self.tooWide)
        browser.regionDidSettle(Self.region(latitude: 48.03))
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.areaPrompt == .search)
    }

    @Test("a search that fails has still used up the tap")
    func failedSearchIsNotRepeatedByAZoom() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .failure(CommunityFailure.unreachable)
        let browser = Self.openedZoomedOut(over: transport)
        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        browser.regionDidSettle(Self.tooWide)
        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.areaPrompt == .search)
        #expect(browser.state == .failed(.unreachable))
    }

    @Test("leaving the tab while zoomed out withdraws the search")
    func leavingTheTabWithdrawsTheSearch() async {
        let transport = StubCommunityTransport()
        let browser = Self.openedZoomedOut(over: transport)
        browser.stopBrowsing()
        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.isEmpty)
        #expect(browser.state == .idle)
    }

    /// An answer kept from the last visit is what the tap opened onto, an
    /// empty one included, so a zoom only offers.
    @Test("coming back zoomed out to an answered area asks nothing", arguments: [0, 1])
    func returningZoomedOutToAnAnswerAsksNothing(rows: Int) async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success(rows == 0 ? [] : [.stub()])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)

        browser.stopBrowsing()
        browser.regionDidSettle(Self.tooWide)
        browser.startBrowsing()
        #expect(browser.nearbyListings.count == rows)
        browser.regionDidSettle(Self.region(latitude: 48.03))
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.nearbyListings.count == rows)
        #expect(browser.areaPrompt == .search)
    }

    /// A name is another question with a list of its own. Were it to use up
    /// the tap, zooming in would claim an area nobody looked at is empty.
    @Test("a typed search leaves the first region to be asked about")
    func typedSearchLeavesTheTapStanding() async {
        let transport = StubCommunityTransport()
        let browser = Self.openedZoomedOut(over: transport)
        browser.search(matching: "ridge")
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.isEmpty)

        browser.regionDidSettle(Self.region())
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
    }
}
