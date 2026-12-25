//
//  CommunityBrowserTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing

/// What the map moving does to the community list, and what it must not do.
@MainActor
@Suite("Community browser")
struct CommunityBrowserTests {
    /// The whole bargain of the section: a hiker who never asks for it never
    /// puts a request on the radio.
    @Test("panning asks nothing until the hiker opts in")
    func panningIsFreeUntilOptedIn() {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        for latitude in [47.6, 48.0, 48.4, 48.8] {
            browser.regionDidSettle(communityRegion(latitude: latitude))
        }
        #expect(transport.recording.nearbyRequests.isEmpty)
        #expect(browser.issuedRequests == 0)
        #expect(browser.titleSearch.requestsInFlight == 0)
    }

    /// Only the hiker's tap spends anything, however far the map has gone.
    @Test("a pan to somewhere else asks nothing")
    func panningAsksNothingWhileBrowsing() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
    }

    @Test("searching the visible area asks about where the map is now")
    func searchingTheVisibleAreaAsks() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 2)
        #expect(transport.recording.nearbyRequests.last?.coordinate.latitude == 48.03)
    }

    /// The page is the question's own: see
    /// ``CommunityQueryPolicy/resultLimit(for:)`` for where the line is and
    /// why.
    @Test("a search asks for a page as long as its area is wide")
    func aWideSearchAsksForALongerPage() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        browser.regionDidSettle(communityRegion(spanMeters: 150_000))
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(
            transport.recording.nearbyLimits
                == [CommunityQueryPolicy.resultLimit, CommunityQueryPolicy.wideResultLimit]
        )
    }

    /// The pill stands for the whole of the *Community* tab, so a tap with the
    /// map where the list already describes is a hiker asking for that list
    /// again.
    @Test("searching an area that is already answered asks again")
    func searchingAnAnsweredAreaReasks() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        browser.searchVisibleArea()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.count == 2)
        #expect(transport.recording.nearbyRequests.last?.coordinate.latitude == communityRegion().center.latitude)
    }

    /// It is still a tap that spends the request and nothing else. The pill
    /// being permanent must not turn a pan into a query.
    @Test("a pan still asks nothing without a tap")
    func panningStillSpendsNothing() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.regionDidSettle(communityRegion(latitude: 48.06))
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
    }

    /// Above the ceiling a nearby result means "somewhere on this continent",
    /// so there is nothing to ask and something to say.
    @Test("zoomed out past the ceiling, the map asks the hiker to zoom in")
    func continentalZoomPromptsAZoom() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        browser.regionDidSettle(communityRegion(spanMeters: 2_000_000))
        #expect(browser.isTooFarOut)
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.count == 1)
    }

    /// Results that were true when they arrived are better than an error
    /// where a list was, so a failed refresh keeps the rows and says so
    /// separately.
    @Test("a failed refresh keeps the rows already on screen")
    func failureKeepsResults() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub()])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .failure(.unreachable)
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(browser.nearbyListings.count == 1)
        #expect(browser.state == .failed(.unreachable))
    }

    /// A region that failed must stay askable, or the hiker's only recourse
    /// is to pan away and back.
    @Test("retrying asks about the failed region again")
    func retryReopensTheRegion() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .failure(.unreachable)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.count == 1)

        transport.listingsResult = .success([.stub()])
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 2)
        #expect(browser.nearbyListings.count == 1)
    }

    /// A second question could only queue behind the first, so it is refused
    /// even about somewhere new.
    @Test("a tap about a newer region asks nothing while a search is out")
    func newerRegionWaitsForTheSearchThatIsOut() async {
        let transport = StubCommunityTransport()
        let gate = TestGate()
        transport.listingsResult = .success([.stub()])
        transport.beforeListingsReturn = { await gate.wait() }

        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        #expect(browser.issuedRequests == 1, "the tap asked nothing")
        await settleDelegateHop(until: "the question to be out") { gate.isHolding }
        gate.open()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.map(\.coordinate.latitude) == [47.63])
    }

    @Test("hiding the section clears the list")
    func stoppingClearsResults() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub()])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        browser.stopBrowsing()
        #expect(browser.nearbyListings.isEmpty)
        #expect(browser.state == .settled)
        #expect(!browser.isBrowsing)
        #expect(browser.areaName == nil)
    }

    /// Coming back asks nothing, so whatever was left standing would stay: the
    /// pill spinning, or the list saying that a search failed.
    @Test("leaving over a failure or a search still out leaves neither behind", arguments: [true, false])
    func stoppingLeavesNoFailureAndNoSearch(hasFailed: Bool) async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub()])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        let gate = TestGate(isOpen: hasFailed)
        transport.beforeListingsReturn = { await gate.wait() }
        transport.listingsResult = .failure(.unreachable)
        browser.searchVisibleArea()
        await settleDelegateHop(until: "the search to fail, or to be held") {
            hasFailed ? browser.requestsInFlight == 0 : gate.isHolding
        }
        #expect(browser.state == (hasFailed ? .failed(.unreachable) : .searching))

        browser.stopBrowsing()
        browser.startBrowsing()
        #expect(browser.state == .settled)
        #expect(browser.nearbyListings.count == 1)

        gate.open()
        await settleRequests(of: browser)
        #expect(browser.state == .settled, "the search that was left says nothing")
    }

    /// Typing a trail's name is asking for it by name, wherever the hiker is
    /// and whether or not the map layer is on.
    @Test("a typed query searches without opting in")
    func titleSearchNeedsNoOptIn() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub()])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.titleSearch.search(matching: "  Pilis  ")
        await settleRequests(of: browser)

        #expect(transport.recording.titleQueries == ["Pilis"])
        #expect(browser.titleSearch.matchingListings.count == 1)
    }

    /// The two questions keep their own answers, so a typed search never
    /// stands in for the map's.
    @Test("a title search leaves the nearby results alone")
    func titleSearchKeepsNearbyResults() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "nearby")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .success([.stub(id: "typed")])
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        #expect(browser.titleSearch.matchingListings.map(\.id) == ["typed"])
        #expect(browser.nearbyListings.map(\.id) == ["nearby"])
    }

    /// The reported bug, from the other side: with a title in the field,
    /// panning far enough used to replace what was typed with unrelated
    /// nearby hikes, under a heading that still said *Community Hikes*.
    @Test("a pan during a title search cannot overwrite the matches")
    func panningKeepsTitleMatches() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "nearby")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .success([.stub(id: "typed")])
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        transport.listingsResult = .success([.stub(id: "panned")])
        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(browser.titleSearch.matchingListings.map(\.id) == ["typed"])
        #expect(browser.nearbyListings.map(\.id) == ["panned"])
    }

    /// Clearing the field drops the matches and nothing else — including
    /// above the zoom ceiling, where the old fix depended on a replacement
    /// query the policy refuses to make, and so left the title matches on
    /// screen.
    @Test("clearing the query above the zoom ceiling still drops the matches")
    func clearingQueryAboveTheCeilingDropsMatches() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "nearby")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .success([.stub(id: "typed")])
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        // Zoomed out past the ceiling, where the policy refuses to ask
        // anything: see ``CommunityQueryPolicy/maximumRadiusMeters``.
        browser.regionDidSettle(communityRegion(spanMeters: 600_000))
        await settleRequests(of: browser)
        browser.titleSearch.search(matching: "")
        await settleRequests(of: browser)

        #expect(browser.titleSearch.matchingListings.isEmpty)
        #expect(browser.nearbyListings.map(\.id) == ["nearby"])
    }

    /// A typed search belongs to the field rather than to the section, so
    /// hiding the section takes the map's answer and leaves the hiker's own
    /// question standing.
    @Test("hiding the section keeps the title matches")
    func stoppingKeepsTitleMatches() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "nearby")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .success([.stub(id: "typed")])
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        browser.stopBrowsing()
        #expect(browser.nearbyListings.isEmpty)
        #expect(browser.titleSearch.matchingListings.map(\.id) == ["typed"])
    }

    /// A failed title search has nowhere to report itself and must not
    /// borrow the nearby list's place to do it.
    @Test("a failed title search leaves the nearby state alone")
    func failedTitleSearchKeepsNearbyState() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "nearby")])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .failure(.unreachable)
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        #expect(browser.state == .settled)
        #expect(browser.nearbyListings.map(\.id) == ["nearby"])
    }

    @Test("a launch with no transport does nothing at all")
    func absentTransportIsInert() {
        let browser = CommunityBrowser(transport: nil, blockList: .scratch())
        #expect(!browser.hasTransport)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        browser.titleSearch.search(matching: "Pilis")
        #expect(browser.issuedRequests == 0)
        #expect(browser.titleSearch.requestsInFlight == 0)
        #expect(browser.nearbyListings.isEmpty)
        #expect(browser.titleSearch.matchingListings.isEmpty)
    }
}
