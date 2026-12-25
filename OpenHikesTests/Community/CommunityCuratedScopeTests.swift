//
//  CommunityCuratedScopeTests.swift
//  OpenHikesTests
//
//  Which taps ask for OpenStreetMap's trails, and what the hiker is told when
//  it refuses. The rows show neither: they are the same whether Overpass was
//  asked or not, and a refused search looks like an area with no waymarked
//  routes. So these read what the transport was handed and what the caption
//  says.
//
//  What a hiker does to reach the trails asks for them. A request the app makes
//  for itself does not, because Overpass allows each address only a few.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Community curated scope")
struct CommunityCuratedScopeTests {
    /// A browser that has opted in and answered once.
    private func browsing(
        _ transport: StubCommunityTransport,
        blocks: CommunityBlockList = .scratch()
    ) async -> CommunityBrowser {
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        return browser
    }
}

// MARK: - A hiker's own taps ask OpenStreetMap

extension CommunityCuratedScopeTests {
    /// Without them the list opens looking empty wherever they are the answer.
    @Test("opening the tab asks for the curated trails too")
    func optingInAsksOverpass() async {
        let transport = StubCommunityTransport()
        _ = await browsing(transport)

        #expect(transport.recording.nearbyScopes == [.withCuratedTrails])
    }

    @Test("Search this area asks for the curated trails too")
    func searchingTheAreaAsksOverpass() async {
        let transport = StubCommunityTransport()
        let browser = await browsing(transport)

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyScopes == [.withCuratedTrails, .withCuratedTrails])
    }

    /// What *Try Again* runs. Without the trails, a rate-limited hiker would
    /// have no way back to them.
    @Test("asking again about the same area still asks for both")
    func askingAgainAsksOverpass() async {
        let transport = StubCommunityTransport()
        let browser = await browsing(transport)

        browser.searchVisibleArea()
        await settleRequests(of: browser)
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(
            transport.recording.nearbyScopes
                == [.withCuratedTrails, .withCuratedTrails, .withCuratedTrails]
        )
    }

    /// An OpenStreetMap route has no author to block, so asking for them again
    /// would spend requests on the same trails.
    @Test("refilling after a block asks for the published hikes alone")
    func blockRefillIsPublishedOnly() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = await browsing(transport, blocks: blocks)

        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyScopes == [.withCuratedTrails, .publishedOnly])
    }
}

// MARK: - While both halves are out

extension CommunityCuratedScopeTests {
    /// One flag for both halves, because the merge is one request.
    @Test("a search is in flight until both halves have come back")
    func searchingSpansBothHalves() async {
        let transport = StubCommunityTransport()
        let held = TestGate()
        let browser = await browsing(transport)
        #expect(!browser.isSearching)

        transport.beforeListingsReturn = { await held.wait() }
        browser.searchVisibleArea()
        #expect(browser.isSearching, "the question is open until it is answered")

        await settleDelegateHop(until: "the question to be out") { held.isHolding }
        held.open()
        await settleRequests(of: browser)
        #expect(!browser.isSearching)
    }

    /// The pill is dimmed meanwhile, and this is the guard behind that. A
    /// second search could only wait for the first, and then spend another
    /// request.
    @Test("a tap while a search is out spends nothing")
    func aTapDuringASearchIsRefused() async {
        let transport = StubCommunityTransport()
        let held = TestGate()
        let browser = await browsing(transport)
        transport.beforeListingsReturn = { await held.wait() }
        browser.searchVisibleArea()
        let issued = browser.issuedRequests

        browser.searchVisibleArea()

        #expect(browser.issuedRequests == issued)
        await settleDelegateHop(until: "the question to be out") { held.isHolding }
        held.open()
        await settleRequests(of: browser)
    }
}

// MARK: - What the caption says

extension CommunityCuratedScopeTests {
    @Test("an area with no OpenStreetMap trails in it captions the pill")
    func anEmptyAreaCaptionsThePill() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "theirs")])
        transport.curatedOutcome = .trails(0)
        let browser = await browsing(transport)

        #expect(browser.curatedNotice == .noTrailsHere)
        #expect(browser.state == .loaded, "an empty half is not a failed search")
        #expect(browser.nearbyListings.map(\.id) == ["theirs"], "the published half is untouched")
    }

    /// No trail is in the rows, and there is still nothing to say: the count is
    /// what the listing pass found, and the page may have had no room for them.
    @Test("a search that found trails captions nothing")
    func foundTrailsCaptionNothing() async {
        let transport = StubCommunityTransport()
        transport.curatedOutcome = .trails(12)
        let browser = await browsing(transport)

        #expect(browser.curatedNotice == nil)
    }

    @Test("a rate-limited curated half is reported without failing the search")
    func rateLimitIsReportedBesideTheRows() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        transport.curatedOutcome = .outage(.rateLimited(retryAfter: 60))
        let browser = await browsing(transport)

        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == .outage(.rateLimited(retryAfter: 60)))
        #expect(browser.state == .loaded, "the published half answered, so the search worked")
        #expect(browser.nearbyListings.map(\.id) == ["theirs"])
    }

    @Test("a search that reaches OpenStreetMap again clears the notice")
    func aGoodSearchClearsTheNotice() async {
        let transport = StubCommunityTransport()
        transport.curatedOutcome = .outage(.rateLimited(retryAfter: 60))
        let browser = await browsing(transport)
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        #expect(browser.curatedNotice != nil)

        transport.curatedOutcome = .trails(4)
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == nil)
    }

    /// Its answer says nothing about the trails, because it did not ask, and
    /// the address may still be rate-limited.
    @Test("a published-only refresh leaves a standing notice alone")
    func aPublishedOnlyRefreshKeepsTheNotice() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        transport.curatedOutcome = .outage(.rateLimited(retryAfter: 60))
        let browser = await browsing(transport, blocks: blocks)
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        #expect(browser.curatedNotice == .outage(.rateLimited(retryAfter: 60)))

        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == .outage(.rateLimited(retryAfter: 60)))
    }

    @Test("dismissing the caption takes it off the button")
    func dismissingTakesTheCaptionOff() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "theirs")])
        transport.curatedOutcome = .outage(.rateLimited(retryAfter: 60))
        let browser = await browsing(transport)
        #expect(browser.curatedNotice == .outage(.rateLimited(retryAfter: 60)))

        browser.dismissCuratedNotice()

        #expect(browser.curatedNotice == nil)
        #expect(browser.state == .loaded, "a caption is not what says the list worked")
        #expect(browser.nearbyListings.map(\.id) == ["theirs"], "nor what puts rows on screen")
    }

    /// Nothing remembers the *x*: a tap that has just spent a request is owed
    /// what came of it.
    @Test("a search after a dismissal says the same thing again")
    func aDismissedCaptionComesBackOnTheNextSearch() async {
        let transport = StubCommunityTransport()
        transport.curatedOutcome = .outage(.rateLimited(retryAfter: 60))
        let browser = await browsing(transport)
        browser.dismissCuratedNotice()
        #expect(browser.curatedNotice == nil)

        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == .outage(.rateLimited(retryAfter: 60)))
    }

    /// A limit still running says so again on the next tap.
    @Test("leaving the tab takes the notice with it")
    func leavingTheTabClearsTheNotice() async {
        let transport = StubCommunityTransport()
        transport.curatedOutcome = .outage(.unavailable)
        let browser = await browsing(transport)
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        #expect(browser.curatedNotice == .outage(.unavailable))

        browser.stopBrowsing()

        #expect(browser.curatedNotice == nil)
    }
}

// MARK: - Coming back to the tab

/// Coming back asks nothing, so the rows have to be the ones from before. Asked
/// again as ``CommunityNearbyScope/publishedOnly``, the list would come back
/// without its trails.
extension CommunityCuratedScopeTests {
    /// A search, then the tab left. The transport's answer is swapped after the
    /// search, so that asking again would show in the rows as well.
    private func searchedThenLeftAndReturned(
        _ transport: StubCommunityTransport
    ) async -> (browser: CommunityBrowser, askedBefore: [CommunityNearbyScope]) {
        transport.listingsResult = .success([.stub(id: "curated-1"), .stub(id: "theirs")])
        let browser = await browsing(transport)
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        let askedBefore = transport.recording.nearbyScopes
        transport.listingsResult = .success([.stub(id: "re-asked")])
        browser.stopBrowsing()
        return (browser, askedBefore)
    }

    @Test("coming back to an unmoved map keeps the trails it already found")
    func returningKeepsTheRows() async {
        let transport = StubCommunityTransport()
        let (browser, askedBefore) = await searchedThenLeftAndReturned(transport)

        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(
            transport.recording.nearbyScopes == askedBefore,
            "a return visit to an unmoved map is not a question"
        )
        #expect(browser.nearbyListings.map(\.id).sorted() == ["curated-1", "theirs"])
        #expect(browser.state == .loaded)
    }

    /// The map draws ``CommunityBrowser/nearbyListings`` and is told nothing
    /// else about the tab, or the pins would stand over *My Hikes*.
    @Test("the pins come off the map while the tab is away")
    func leavingClearsTheMap() async {
        let transport = StubCommunityTransport()
        let (browser, _) = await searchedThenLeftAndReturned(transport)

        #expect(browser.nearbyListings.isEmpty, "nothing of the list is drawn while it is away")
        #expect(browser.routeLines.isEmpty)

        browser.startBrowsing()
        await settleRequests(of: browser)
        #expect(browser.nearbyListings.map(\.id).sorted() == ["curated-1", "theirs"])
    }

    /// A map that has moved is another question, and the pill is how to ask it.
    @Test("a map that moved while the tab was away is not asked about")
    func aPanWhileAwayAsksNothing() async {
        let transport = StubCommunityTransport()
        let (browser, askedBefore) = await searchedThenLeftAndReturned(transport)

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(
            transport.recording.nearbyScopes == askedBefore,
            "asking about the new area is the hiker's tap"
        )
        #expect(
            browser.nearbyListings.map(\.id).sorted() == ["curated-1", "theirs"],
            "the rows still answer about the area they came back for"
        )
    }

    /// Without its caption a part would read as the area's whole answer, and
    /// the return asks nothing that would correct it. The reason and its wait
    /// were the search's, and do not come back.
    @Test("coming back to a part's rows says again that they are a part")
    func returningToAPartKeepsItsCaption() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "curated-1")])
        transport.curatedOutcome = .partial(.rateLimited(retryAfter: 60))
        let browser = await browsing(transport)
        #expect(browser.curatedNotice == .incomplete(.rateLimited(retryAfter: 60)))

        browser.stopBrowsing()
        #expect(browser.curatedNotice == nil, "nothing of the list is drawn while it is away")
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == .incomplete(.unavailable))
        #expect(browser.nearbyListings.map(\.id) == ["curated-1"])
        #expect(transport.recording.nearbyScopes == [.withCuratedTrails], "the return asked nothing")
    }

    /// The hiker has read it, and a tab switch is no new search to say it again
    /// for.
    @Test("a part's caption dismissed before leaving stays off on the return")
    func aDismissedPartStaysDismissed() async {
        let transport = StubCommunityTransport()
        transport.curatedOutcome = .partial(.unavailable)
        let browser = await browsing(transport)
        browser.dismissCuratedNotice()

        browser.stopBrowsing()
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == nil)
    }

    /// An outage is about the last search and not about the rows.
    @Test("an outage's caption does not come back with the rows")
    func anOutageDoesNotComeBack() async {
        let transport = StubCommunityTransport()
        transport.curatedOutcome = .outage(.unavailable)
        let browser = await browsing(transport)
        #expect(browser.curatedNotice == .outage(.unavailable))

        browser.stopBrowsing()
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(browser.curatedNotice == nil)
    }
}
