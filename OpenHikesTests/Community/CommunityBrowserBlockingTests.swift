//
//  CommunityBrowserBlockingTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

/// What a blocked author does to the two lists the browser keeps, and what a
/// request is allowed to spend while somebody is blocked.
///
/// Its own suite rather than more of `CommunityBrowserTests`: that one is
/// about the map driving the query and the two questions not interfering, and
/// one file holds one `@Suite`.
@MainActor
@Suite("Community browser blocking")
struct CommunityBrowserBlockingTests {
    /// The two lists answer different questions and are kept apart on purpose,
    /// so the one thing they must not disagree about is who is hidden.
    @Test("a blocked author is gone from both result sets")
    func blockingFiltersBothQuestions() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([
            .stub(id: "theirs", authorID: "author-1"),
            .stub(id: "somebody-else", authorID: "author-2"),
        ])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        blocks.block(.stub(authorID: "author-1"))

        #expect(browser.nearbyListings.map(\.id) == ["somebody-else"])
        #expect(browser.titleSearch.matchingListings.map(\.id) == ["somebody-else"])
    }

    @Test("block changes invalidate Settings and both browser lists")
    func blockChangesInvalidateAllReaders() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        let listing = CommunityListing.stub(id: "theirs", authorID: "author-1")
        transport.listingsResult = .success([listing])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)
        let requestsBefore = browser.issuedRequests
        let settings = ObservationCounter { _ = blocks.authors }
        let nearby = ObservationCounter { _ = browser.nearbyListings }
        let matching = ObservationCounter { _ = browser.titleSearch.matchingListings }
        let membership = ObservationCounter { _ = blocks.isBlocked(listing) }
        let exclusions = ObservationCounter { _ = blocks.blockedIDs }
        let empty = ObservationCounter { _ = blocks.isEmpty }
        let counters = [settings, nearby, matching, membership, exclusions, empty]

        for step in 1...4 {
            switch step {
            case 1, 3: blocks.block(listing)
            case 2: listing.blockableAuthorID.map(blocks.unblock)
            default: blocks.unblockAll()
            }
            await settleDelegateHop(until: "all block-list readers observe the change") {
                counters.allSatisfy { $0.count == step }
            }
            #expect(counters.allSatisfy({ $0.count == step }))
            let isBlocked = step.isMultiple(of: 2) == false
            #expect(blocks.authors.isEmpty == !isBlocked)
            #expect(browser.nearbyListings.isEmpty == isBlocked)
            #expect(browser.titleSearch.matchingListings.isEmpty == isBlocked)
        }
        #expect(browser.issuedRequests == requestsBefore)
        #expect(transport.recording.titleQueries == ["Pilis"])
    }

    /// The filter is applied where the lists are read rather than where the
    /// results land, which is what makes a block reach rows already on screen
    /// — the case that matters, since blocking is reached from a hike opened
    /// out of one of these lists.
    @Test("a block reaches results that are already on screen")
    func blockingHidesRowsWithoutAnotherRequest() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        let requestsBefore = browser.issuedRequests

        blocks.block(.stub(authorID: "author-1"))

        #expect(browser.nearbyListings.isEmpty)
        #expect(browser.issuedRequests == requestsBefore)
    }

    /// The other half of filtering on read: the rows were hidden rather than
    /// thrown away, so undoing a block does not cost a round trip either.
    @Test("unblocking gives the rows back without asking again")
    func unblockingRestoresRows() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        blocks.block(.stub(authorID: "author-1"))
        let requestsBefore = browser.issuedRequests

        blocks.unblock("author-1")

        #expect(browser.nearbyListings.map(\.id) == ["theirs"])
        #expect(browser.issuedRequests == requestsBefore)
    }

    /// A region whose every row is blocked out draws the same empty state as a
    /// region with nothing in it, which is the honest answer: there is nothing
    /// here for this hiker to see.
    @Test("a region of nothing but blocked hikes still reports loaded")
    func blockingEverythingIsNotAFailure() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        blocks.block(.stub(authorID: "author-1"))
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(browser.nearbyListings.isEmpty)
        #expect(browser.state == .settled)
    }

    /// The rows of the area before stay up while the next one is being asked
    /// about, and a hike opened from them can be blocked.
    @Test("a block that empties the last area's list keeps the search for the next one")
    func blockKeepsTheSearchForAnotherArea() async throws {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        let gate = TestGate()
        transport.beforeListingsReturn = { await gate.wait() }
        transport.listingsResult = .success([.stub(id: "somebody-else", authorID: "author-2")])
        let next = communityRegion(latitude: 48.2)
        browser.regionDidSettle(next)
        browser.searchVisibleArea()
        await settleDelegateHop(until: "the search for the next area to be out") { gate.isHolding }

        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        gate.open()
        await settleRequests(of: browser)

        let area = try #require(CommunityQueryPolicy.searchArea(for: next))
        #expect(transport.recording.nearbyRequests.last == area)
        #expect(transport.recording.nearbyScopes == Array(repeating: .withCuratedTrails, count: 3))
        #expect(browser.nearbyListings.map(\.id) == ["somebody-else"])

        // The search is over, so the next refill is about the rows again.
        blocks.block(.stub(authorID: "author-2"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.last == area)
        #expect(transport.recording.nearbyScopes.last == .publishedOnly)
    }

    /// The budget half of blocking: a request must not spend its twenty-five
    /// rows on hikes the hiker will never be shown. See
    /// `CommunityPageBudgetTests` for what the transport does with the set.
    @Test("every request carries the blocked authors with it")
    func requestsCarryTheExclusionSet() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        blocks.block(.stub(authorID: "author-1"))
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        browser.titleSearch.search(matching: "Pilis")
        await settleRequests(of: browser)

        #expect(transport.recording.exclusions.count == 2)
        #expect(transport.recording.exclusions.allSatisfy { $0 == ["author-1"] })
    }

    /// Blocking one person must not empty the map. A page that was entirely
    /// theirs leaves nothing on screen, and the hiker has no reason to think
    /// panning away and back would help.
    @Test("a block that empties the list asks again")
    func emptyingTheListRefills() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        transport.listingsResult = .success([
            .stub(id: "theirs", authorID: "author-1"),
            .stub(id: "somebody-else", authorID: "author-2"),
        ])
        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 2)
        #expect(transport.recording.exclusions.last == ["author-1"])
        #expect(browser.nearbyListings.map(\.id) == ["somebody-else"])
    }

    /// The ordinary block — a few rows out of twenty-five — must not put a
    /// request on the radio. There is still a list to look at.
    @Test("a block that leaves rows standing asks nothing")
    func aPartialBlockDoesNotRefill() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([
            .stub(id: "theirs", authorID: "author-1"),
            .stub(id: "somebody-else", authorID: "author-2"),
        ])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 1)
        #expect(browser.nearbyListings.map(\.id) == ["somebody-else"])
    }

    // MARK: A block is not an answer to the map's question

    /// A refill that asked about the map as it is now would replace the list
    /// with a different area's hikes, for a hiker who only blocked somebody.
    @Test("a block refills the area on screen, not wherever the map has drifted")
    func blockRefillsTheAnsweredArea() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)

        browser.regionDidSettle(communityRegion(latitude: 48.03))

        transport.listingsResult = .success([.stub(id: "somebody-else", authorID: "author-2")])
        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)

        #expect(
            transport.recording.nearbyRequests.last?.coordinate.latitude == 47.63,
            "the refill asks about the area the emptied rows answered"
        )
        #expect(browser.nearbyListings.map(\.id) == ["somebody-else"])
    }

    /// And the pill is left alone: its next tap is still about the map.
    @Test("a tap after a block refill asks about where the map is")
    func aTapAfterARefillAsksAboutTheMap() async {
        let transport = StubCommunityTransport()
        let blocks = CommunityBlockList.scratch()
        transport.listingsResult = .success([.stub(id: "theirs", authorID: "author-1")])
        let browser = CommunityBrowser(transport: transport, blockList: blocks)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleRequests(of: browser)
        let askedBefore = browser.issuedRequests

        browser.regionDidSettle(communityRegion(latitude: 48.03))
        transport.listingsResult = .success([.stub(id: "somebody-else", authorID: "author-2")])
        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)

        #expect(browser.issuedRequests == askedBefore + 1, "one refill, and only one")
        browser.searchVisibleArea()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.last?.coordinate.latitude == 48.03)
    }
}
