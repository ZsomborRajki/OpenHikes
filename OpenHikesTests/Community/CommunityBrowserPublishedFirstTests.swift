//
//  CommunityBrowserPublishedFirstTests.swift
//  OpenHikesTests
//
//  The published hikes go up while the OpenStreetMap trails are still coming,
//  and the search is not over until they have.
//
//  Its own file for the reason the route-lines suite has one: a different
//  question about the same object — not *what* a nearby answer draws but *in
//  what order it arrives* — and every case here holds the curated half open,
//  which none of the other suites do.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// What a *Search this area* tap draws while Overpass is still thinking.
@MainActor
@Suite("Community browser published hikes first")
struct CommunityBrowserPublishedFirstTests {
    private static let outline = [
        RouteCoordinate(latitude: 47.63, longitude: 12.86),
        RouteCoordinate(latitude: 47.64, longitude: 12.87),
    ]

    private static let trail = CommunityListing.curatedStub(id: "trail")

    /// A browser that has opened the tab and drawn the published half, with
    /// the curated half held behind the returned gate.
    private func publishedHalfDrawn(
        _ published: [CommunityListing] = [.stub(id: "published")],
        blockList: CommunityBlockList = .scratch(),
        areaNames: (any CommunityAreaNaming)? = nil
    ) async -> (browser: CommunityBrowser, transport: StubCommunityTransport, gate: AsyncGate) {
        let transport = StubCommunityTransport()
        let gate = AsyncGate()
        transport.listingsResult = .success(published)
        transport.curatedHalf = (rows: [Self.trail], gate: gate)
        transport.outlinesResult = .success(["published": Self.outline])
        transport.broughtOutlines = ["trail": Self.outline]
        let browser = CommunityBrowser(transport: transport, blockList: blockList, areaNames: areaNames)
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleDelegateHop(until: "the published half to be drawn") {
            !browser.nearbyListings.isEmpty
        }
        return (browser, transport, gate)
    }

    /// The request: CloudKit answered in a moment and the list sat empty for
    /// the ten seconds Overpass took. The rows go up at once; the spinner does
    /// not come down until the trails have landed beside them.
    @Test("the published hikes are drawn while the search is still running")
    func publishedHikesDrawnWhileSearching() async {
        let (browser, _, gate) = await publishedHalfDrawn()

        #expect(browser.nearbyListings.map(\.id) == ["published"])
        #expect(browser.state == .refreshing, "rows on screen, request in flight")
        #expect(browser.isSearching, "the pill spins until OpenStreetMap has answered")

        await gate.open()
        await settleRequests(of: browser)

        #expect(browser.nearbyListings.map(\.id) == ["published", "trail"])
        #expect(browser.state == .loaded)
        #expect(!browser.isSearching)
    }

    /// The published lines are drawn with their rows, and the whole answer
    /// brings the trails': dropping the lines already on the map and asking for
    /// them again would blink every one of them off and back.
    @Test("the whole answer keeps the published lines, and brings the trails' without asking")
    func wholeAnswerKeepsPublishedLines() async {
        let (browser, transport, gate) = await publishedHalfDrawn()
        await settleDelegateHop(until: "the published half's lines to be drawn") {
            !browser.routeLines.isEmpty
        }
        #expect(browser.routeLines.map(\.id) == ["published"])

        await gate.open()
        await settleRequests(of: browser)

        #expect(transport.recording.outlineRequests == [["published"]])
        #expect(browser.routeLines.map(\.id) == ["published", "trail"])
    }

    /// The other way round: trails off the device while CloudKit is slow.
    @Test("trails drawn first keep their lines while the published hikes' are asked for")
    func wholeAnswerKeepsTrailLines() async {
        let transport = StubCommunityTransport()
        let (answerGate, outlineGate) = (AsyncGate(), AsyncGate())
        transport.listingsResult = .success([Self.trail])
        transport.curatedHalf = (rows: [.stub(id: "published")], gate: answerGate)
        transport.broughtOutlines = ["trail": Self.outline]
        transport.outlinesResult = .success(["published": Self.outline])
        transport.beforeOutlinesReturn = { await outlineGate.wait() }
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        await settleDelegateHop(until: "the trails to be drawn") { !browser.nearbyListings.isEmpty }
        #expect(browser.routeLines.map(\.id) == ["trail"], "in the same pass as the row")
        #expect(browser.rowSketch(of: "trail") != nil)

        // Another line for the same route, which must not replace the drawn one.
        transport.broughtOutlines = ["trail": Self.outline.reversed()]
        await answerGate.open()
        await settleDelegateHop(until: "the published hikes' lines to be asked for") {
            !transport.recording.outlineRequests.isEmpty
        }
        #expect(browser.nearbyListings.map(\.id) == ["trail", "published"])
        #expect(browser.routeLines.map(\.id) == ["trail"])
        #expect(browser.routeLines.first?.coordinates == Self.outline)

        await outlineGate.open()
        await settleRequests(of: browser)
        #expect(transport.recording.outlineRequests == [["published"]])
        #expect(browser.routeLines.map(\.id) == ["trail", "published"])
    }

    /// Kept rows make a return visit free — but these are half an answer, and
    /// keeping them as a whole one would strand the list without its trails
    /// until the hiker thought to search again.
    @Test("leaving the tab before the trails land asks again on return")
    func leavingMidSearchAsksAgain() async {
        let (browser, transport, gate) = await publishedHalfDrawn()

        browser.stopBrowsing()
        await gate.open()
        await settleRequests(of: browser)
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 2)
        #expect(transport.recording.nearbyScopes.last == .withCuratedTrails)
        #expect(browser.nearbyListings.map(\.id) == ["published", "trail"])
    }

    /// Too far out, the return asks nothing yet, so the rows have only the name
    /// that landed while the tab was away.
    @Test("half an answer comes back under its name on a map zoomed too far out to ask")
    func halfAnAnswerComesBackNamed() async {
        let blocks = CommunityBlockList.scratch()
        let nameGate = AsyncGate()
        let names = StubAreaNames(answer: "Esztergom")
        names.beforeNameReturns = { await nameGate.wait() }
        let (browser, transport, gate) = await publishedHalfDrawn(
            [.stub(id: "theirs", authorID: "author-1")],
            blockList: blocks,
            areaNames: names
        )

        browser.stopBrowsing()
        await nameGate.open()
        await gate.open()
        await settleRequests(of: browser)
        await settleDelegateHop(until: "the name to land") { browser.areaName != nil }
        browser.regionDidSettle(communityRegion(spanMeters: 600_000))
        browser.startBrowsing()

        #expect(browser.isTooFarOut)
        #expect(browser.nearbyListings.map(\.id) == ["theirs"])
        #expect(browser.areaName == "Esztergom")

        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.count == 1, "the search still owed waits for the hiker to zoom in")
    }

    /// A refill after a block supersedes the search still fetching the trails,
    /// so asking for the published hikes alone would quietly cancel them.
    @Test("a block while the trails are coming re-asks for them too")
    func blockMidSearchKeepsTheTrails() async {
        let blocks = CommunityBlockList.scratch()
        let (browser, transport, gate) = await publishedHalfDrawn(
            [.stub(id: "theirs", authorID: "author-1")],
            blockList: blocks
        )

        transport.listingsResult = .success([.stub(id: "somebody-else", authorID: "author-2")])
        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await gate.open()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyScopes == [.withCuratedTrails, .withCuratedTrails])
        #expect(browser.nearbyListings.map(\.id) == ["somebody-else", "trail"])
    }

    /// Cancelling a search does not stop it, so without the wait two would be
    /// out at once. The typed name is asked last, by the same steps, so a refill
    /// that had not waited would have reached the transport before it.
    @Test("a refill waits for the search it supersedes")
    func refillWaitsForTheSearchItSupersedes() async {
        let blocks = CommunityBlockList.scratch()
        let (browser, transport, gate) = await publishedHalfDrawn(
            [.stub(id: "theirs", authorID: "author-1")],
            blockList: blocks
        )

        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        browser.titleSearch.search(matching: "Pilis")
        await settleDelegateHop(until: "the typed name to be asked") {
            transport.recording.titleQueries == ["Pilis"]
        }
        #expect(transport.recording.nearbyRequests.count == 1, "the first search has not come back")

        await gate.open()
        await settleRequests(of: browser)
        #expect(transport.recording.nearbyRequests.count == 2)
        #expect(transport.recording.nearbyOverlap.most == 1)
    }

    /// A published half whose lines failed is not a published half with
    /// lines. Before the early rows, one outline request followed the whole
    /// answer; the whole answer still has to ask again for any the first
    /// request did not bring, or a blip leaves the hiker's own hikes lineless.
    @Test("lines the published half failed to get are asked for again")
    func failedEarlyLinesAreAskedAgain() async {
        let transport = StubCommunityTransport()
        let gate = AsyncGate()
        transport.listingsResult = .success([.stub(id: "published")])
        transport.curatedHalf = (rows: [Self.trail], gate: gate)
        transport.broughtOutlines = ["trail": Self.outline]
        transport.outlinesResult = .failure(.unreachable)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(communityRegion())
        browser.startBrowsing()
        // The nearby request is held at the gate, so one in flight is it.
        await settleDelegateHop(until: "the published half's failed line request to finish") {
            !transport.recording.outlineRequests.isEmpty && browser.requestsInFlight <= 1
        }

        transport.outlinesResult = .success(["published": Self.outline])
        await gate.open()
        await settleRequests(of: browser)

        #expect(transport.recording.outlineRequests == [["published"], ["published"]])
        #expect(browser.routeLines.map(\.id) == ["published", "trail"])
    }

    /// A failure brings no rows, so it cannot turn the published half on
    /// screen into a whole answer — and a return visit that believed it had
    /// would never ask for the trails.
    @Test("a failed refill over the published half still asks again on return")
    func failedRefillStillAsksAgain() async {
        let blocks = CommunityBlockList.scratch()
        let (browser, transport, gate) = await publishedHalfDrawn(
            [.stub(id: "theirs", authorID: "author-1")],
            blockList: blocks
        )

        transport.listingsResult = .failure(.unreachable)
        blocks.block(.stub(authorID: "author-1"))
        browser.refreshAfterBlock()
        await gate.open()
        await settleRequests(of: browser)
        #expect(browser.state == .failed(.unreachable))

        browser.stopBrowsing()
        transport.listingsResult = .success([.stub(id: "somebody-else", authorID: "author-2")])
        browser.startBrowsing()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyScopes == [.withCuratedTrails, .withCuratedTrails, .withCuratedTrails])
        #expect(browser.nearbyListings.map(\.id) == ["somebody-else", "trail"])
    }
}
