//
//  CommunityBrowserRowSketchTests.swift
//  OpenHikesTests
//
//  The line a shared hike's row leads with: the outline the map draws for the
//  same listing, fitted for a row as it lands and dropped with it. See
//  `CommunityOutline.swift`.
//
//  What the map gets to draw is `CommunityBrowserRouteLinesTests`' question.
//  This one is the row's: the same answer, small, and none where no line
//  came.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Community browser row sketches")
struct CommunityBrowserRowSketchTests {
    private static let region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86),
        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
    )

    /// North-east in two legs far longer than a row can thin away.
    private static let outline = [
        RouteCoordinate(latitude: 47.63, longitude: 12.86),
        RouteCoordinate(latitude: 47.64, longitude: 12.86),
        RouteCoordinate(latitude: 47.64, longitude: 12.88),
    ]

    /// A browser holding a page of published hikes and the outlines given.
    private func loaded(
        _ listings: [CommunityListing],
        outlines: [String: [RouteCoordinate]]
    ) async -> CommunityBrowser {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success(listings)
        transport.outlinesResult = .success(outlines)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region)
        browser.startBrowsing()
        await settleRequests(of: browser)
        return browser
    }

    @Test("a nearby answer brings each row the line the map draws, and a hike with no shape has none")
    func anAnswerBringsEachRowItsLine() async throws {
        let browser = await loaded(
            [.stub(id: "ridge"), .stub(id: "summit", submissionID: "submission-2")],
            outlines: ["ridge": Self.outline]
        )

        let sketch = try #require(browser.rowSketch(of: "ridge"))
        #expect(sketch == HikeLineSketch(route: Self.outline))
        #expect(sketch.runs.map(\.count) == [3], "one run, with the corner a row can show")
        #expect(browser.routeLines.map(\.id) == ["ridge"], "the same listing the map has a line for")
        #expect(browser.rowSketch(of: "summit") == nil)
        #expect(browser.rowSketch(of: "never-listed") == nil)
    }

    /// The row's line is kept with the outline, so nothing has to remember
    /// to take it away.
    @Test("a row's line goes with its outline")
    func aRowLineGoesWithItsOutline() async {
        let ridge = CommunityListing.stub(id: "ridge")
        let browser = await loaded([ridge], outlines: ["ridge": Self.outline])
        #expect(browser.rowSketch(of: "ridge") != nil)

        browser.forgetTakenDown(ridge)

        #expect(browser.rowSketch(of: "ridge") == nil)
    }

    /// Dropping every outline for a new answer blinked each row still on the
    /// page back to the route symbol until its line came again, and asked
    /// again about hikes whose lines were already in hand.
    @Test("a row still listed in a new answer keeps its line, and is not asked about again")
    func aRowStillListedKeepsItsLine() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.stub(id: "ridge"), .stub(id: "summit", submissionID: "submission-2")])
        transport.outlinesResult = .success(["ridge": Self.outline, "summit": Self.outline])
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region)
        browser.startBrowsing()
        await settleRequests(of: browser)
        let ridge = browser.rowSketch(of: "ridge")
        #expect(ridge != nil)

        transport.listingsResult = .success([.stub(id: "ridge"), .stub(id: "lake", submissionID: "submission-3")])
        // Nothing for the ridge: had it been dropped and asked for again, it
        // would have no line now.
        transport.outlinesResult = .success(["lake": Self.outline])
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 2, "a second answer landed")
        #expect(browser.rowSketch(of: "ridge") == ridge)
        #expect(browser.rowSketch(of: "lake") != nil)
        #expect(browser.rowSketch(of: "summit") == nil, "a listing the new page does not hold loses its line")
        #expect(transport.recording.outlineRequests.last == ["lake"])
        #expect(Set(browser.routeLines.map(\.id)) == ["ridge", "lake"])
    }

    @Test("a route still listed in a new answer keeps its line, and one that left loses it")
    func aRouteStillListedKeepsItsLine() async {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([.curatedStub(id: "ridge"), .curatedStub(id: "summit")])
        transport.broughtOutlines = ["ridge": Self.outline, "summit": Self.outline]
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region)
        browser.startBrowsing()
        await settleRequests(of: browser)
        let ridge = browser.rowSketch(of: "ridge")
        #expect(ridge != nil)

        // The second time the ridge's line was refused.
        transport.listingsResult = .success([.curatedStub(id: "ridge"), .curatedStub(id: "lake")])
        transport.broughtOutlines = ["lake": Self.outline]
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        #expect(transport.recording.nearbyRequests.count == 2, "a second answer landed")
        #expect(browser.rowSketch(of: "ridge") == ridge)
        #expect(browser.rowSketch(of: "lake") != nil)
        #expect(browser.rowSketch(of: "summit") == nil)
        #expect(Set(browser.routeLines.map(\.id)) == ["ridge", "lake"])
    }

    @Test("an outline with no line in it gives its row nothing to draw")
    func anOutlineWithNoLineHasNoSketch() {
        #expect(CommunityOutline(route: []).sketch == nil)
        #expect(CommunityOutline(route: [Self.outline[0]]).sketch == nil)
        #expect(CommunityOutline(route: Self.outline).route.count == Self.outline.count, "the map's line is kept whole")
    }
}
