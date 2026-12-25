//
//  CommunityListIsolationTests.swift
//  OpenHikesTests
//
//  The *Community* list, kept from building its rows again for a search that
//  brings none.
//
//  Counted the way `RenderIsolationTests` counts: an ``ObservationCounter``
//  around the list as the sheet's body builds it, and one around each view
//  that is meant to be told instead. The list's zeros sit beside those, so a
//  write nobody saw cannot pass for one the list was spared.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@MainActor
@Suite("Community list isolation", .timeLimit(.minutes(1)))
struct CommunityListIsolationTests {
    private static func region(latitude: Double = 47.63, kilometers: Double = 20) -> MKCoordinateRegion {
        let degrees = kilometers / 111.32
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: 12.86),
            span: MKCoordinateSpan(latitudeDelta: degrees, longitudeDelta: degrees)
        )
    }

    /// One row of each kind, so that both of the list's sections are built.
    private static let rows = [
        CommunityListing.stub(),
        CommunityListing(
            curated: SeededCuratedTrailSource().served[0],
            editedAt: Date(timeIntervalSinceReferenceDate: 0)
        ),
    ]

    /// The list of hikes the sheet draws, over `browser` and a reviewer's
    /// `queue`.
    private func hikes(
        over browser: CommunityBrowser,
        reviewing queue: CommunityReviewQueue = CommunityReviewQueue(transport: nil)
    ) throws -> MapSheetHikes {
        let container = try Fixture.modelContainer()
        let defaults = Scratch.defaults()
        return MapSheetHikes(
            searchText: "",
            isSearchFocused: false,
            isCompact: false,
            completer: SearchCompleter(),
            recorder: Fixture.recorder(in: container),
            walkSession: TrailWalkSession(context: ModelContext(container)),
            community: browser,
            review: queue,
            settings: StoredSettings(defaults: defaults),
            history: ShownHistory(),
            libraryLines: LibraryLines(openRequests: HikeOpenRequests()),
            selectedHike: nil,
            onOpen: { _ in /* unused */ },
            onSelectResult: { _ in /* unused */ },
            onSelectCompletion: { _ in /* unused */ },
            onSubmitQuery: { /* unused */ },
            onSelectListing: { _, _ in /* unused */ },
            onDelete: { _, _ in /* unused */ },
            onImport: { /* unused */ }
        )
    }

    @Test("a search that fails, its spinner and a zoomed-out map build no row again")
    func searchesStayOutOfTheList() async throws {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success(Self.rows)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)
        #expect(browser.nearbyListings.count == 2, "precondition: the list holds its rows")

        let sheet = try hikes(over: browser)
        let list = ObservationCounter { _ = sheet.communityList }
        let heading = ObservationCounter { _ = CommunityAnswerHeading(browser: browser).body }
        let notices = ObservationCounter { _ = CommunityAnswerNotices(browser: browser).body }

        let gate = TestGate()
        transport.beforeListingsReturn = { await gate.wait() }
        transport.listingsResult = .failure(.unreachable)
        browser.searchVisibleArea()
        await settleDelegateHop(until: "the heading sees the search start") { heading.count == 1 && gate.isHolding }

        gate.open()
        await settleRequests(of: browser)
        #expect(browser.state == .failed(.unreachable))
        await settleDelegateHop(until: "the heading sees it end") { heading.count == 2 }

        let seen = notices.count
        browser.regionDidSettle(Self.region(kilometers: 5000))
        #expect(browser.isTooFarOut)
        await settleDelegateHop(until: "the zoom line sees the map zoomed out") { notices.count == seen + 1 }

        await list.settle()
        #expect(list.count == 0, "the rows are the ones the list already drew")
    }

    /// Every settle writes ``CommunityBrowser/isTooFarOut``, and the views that
    /// read it are always on screen.
    @Test("a pan inside the zoom ceiling builds nothing that says how far out the map is")
    func aPanBuildsNoNotice() async {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)
        let notices = ObservationCounter { _ = CommunityAnswerNotices(browser: browser).body }
        let empty = ObservationCounter { _ = CommunityEmptyRow(browser: browser).body }

        browser.regionDidSettle(Self.region(latitude: 48.5))
        await notices.settle()
        await empty.settle()

        #expect(notices.count == 0)
        #expect(empty.count == 0)
    }

    @Test("a place's name reaches the heading and not the list")
    func theNameStaysWithTheHeading() async throws {
        let transport = StubCommunityTransport()
        transport.listingsResult = .success(Self.rows)
        let gate = TestGate()
        defer { gate.open() }
        let names = StubAreaNames(answer: "Esztergom")
        names.beforeNameReturns = { await gate.wait() }
        let browser = CommunityBrowser(transport: transport, blockList: .scratch(), areaNames: names)
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)
        await settleDelegateHop(until: "the name to be asked for") { gate.isHolding }
        #expect(browser.areaName == nil, "precondition: the rows landed before their name")

        let sheet = try hikes(over: browser)
        let list = ObservationCounter { _ = sheet.communityList }
        let heading = ObservationCounter { _ = CommunityAnswerHeading(browser: browser).body }

        gate.open()
        await settleDelegateHop(until: "the heading sees the name") { heading.count == 1 }
        #expect(browser.areaName == "Esztergom")

        await list.settle()
        #expect(list.count == 0, "a name is the heading's business")
    }

    /// The search results are the only rows on screen that can be a nearby
    /// hike's while the tab is away.
    @Test("a line and a name that land while the tab is away draw nothing until the return")
    func lateLinesWakeNothing() async throws {
        let ridge = CommunityListing.stub(id: "ridge")
        let transport = StubCommunityTransport()
        transport.listingsResult = .success([ridge])
        transport.outlinesResult = .success([
            "ridge": [
                RouteCoordinate(latitude: 47.63, longitude: 12.86),
                RouteCoordinate(latitude: 47.64, longitude: 12.88),
            ],
        ])
        let (lineGate, nameGate) = (TestGate(), TestGate())
        defer {
            lineGate.open()
            nameGate.open()
        }
        transport.beforeOutlinesReturn = { await lineGate.wait() }
        let names = StubAreaNames(answer: "Esztergom")
        names.beforeNameReturns = { await nameGate.wait() }
        let browser = CommunityBrowser(transport: transport, blockList: .scratch(), areaNames: names)
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleDelegateHop(until: "the line and the name to be asked for") {
            lineGate.isHolding && nameGate.isHolding
        }
        browser.stopBrowsing()
        browser.titleSearch.search(matching: "ridge")
        await settleDelegateHop(until: "the search result") { !browser.titleSearch.matchingListings.isEmpty }

        let sheet = try hikes(over: browser)
        let map = ObservationCounter {
            _ = browser.routeLines
            _ = browser.commonsPins
        }
        let list = ObservationCounter {
            _ = sheet.selectedListBinding.wrappedValue
            _ = sheet.communitySuggestionsSection(imported: [:])
            _ = sheet.nearbySuggestionsSection(imported: [:])
        }
        let result = ObservationCounter { _ = CommunityRowMark(listing: ridge, browser: browser).body }
        lineGate.open()
        nameGate.open()
        await settleRequests(of: browser)
        await settleDelegateHop(until: "the name to land") { browser.areaName == "Esztergom" }
        await map.settle()
        #expect(map.count == 0)
        #expect(list.count == 0)
        #expect(result.count == 0)

        browser.startBrowsing()
        await settleDelegateHop(until: "the return to draw the line") {
            map.count > 0 && list.count > 0 && result.count > 0
        }
        #expect(browser.routeLines.map(\.id) == ["ridge"])
    }

    @Test("a decision on its way builds the queue's rows again and not the list")
    func aDecisionStaysWithTheRows() async throws {
        let pending = CommunityPendingSubmission.stub()
        let transport = StubCommunityTransport()
        transport.pendingResult = .success(CommunityReviewBatch(hikes: [pending], photographs: [.stub()]))
        let queue = CommunityReviewQueue(transport: transport)
        queue.startBrowsing()
        await settleDelegateHop(until: "the queue to arrive") { queue.waiting.count == 2 }

        let sheet = try hikes(over: CommunityBrowser(transport: nil, blockList: .scratch()), reviewing: queue)
        let list = ObservationCounter { _ = sheet.communityList }
        let row = ObservationCounter {
            _ = CommunityReviewRow(submissionID: pending.submissionID, queue: queue) {
                /* nothing is opened here */
            } label: {
                Text(verbatim: pending.title)
            }
            .body
        }

        #expect(queue.beginDecision(about: pending.submissionID))
        await settleDelegateHop(until: "the row sees the decision go out") { row.count == 1 }
        queue.endDecision(about: pending.submissionID)
        await settleDelegateHop(until: "the row sees it end") { row.count == 2 }

        await list.settle()
        #expect(list.count == 0, "nothing joined the queue or left it")
    }

    @Test("an answer left on the queue builds its own lines and not the list")
    func anAnswerStaysWithItsLines() async throws {
        let queue = CommunityReviewQueue(transport: nil)
        let sheet = try hikes(over: CommunityBrowser(transport: nil, blockList: .scratch()), reviewing: queue)
        let list = ObservationCounter { _ = sheet.communityList }
        let lines = ObservationCounter { _ = CommunityReviewOutcomeSection(queue: queue).body }

        queue.keep(CommunityReviewOutcome(
            kind: .route,
            submissionID: "submission-1",
            name: "Pilis Ridge",
            ending: .undecided,
            failure: .unreachable
        ))
        await settleDelegateHop(until: "the lines see the answer") { lines.count == 1 }
        queue.markOutcomeRead(about: "submission-1")
        await settleDelegateHop(until: "the lines see it read") { lines.count == 2 }

        await list.settle()
        #expect(list.count == 0)
    }

    @Test("rows that land do build the list again")
    func rowsReachTheList() async throws {
        let transport = StubCommunityTransport()
        let browser = CommunityBrowser(transport: transport, blockList: .scratch())
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)

        let sheet = try hikes(over: browser)
        let list = ObservationCounter { _ = sheet.communityList }
        transport.listingsResult = .success(Self.rows)
        browser.searchVisibleArea()
        await settleRequests(of: browser)

        await settleDelegateHop(until: "the list sees its rows") { list.count > 0 }
    }
}
