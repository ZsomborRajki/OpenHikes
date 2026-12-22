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
    /// A place's name that arrives when the gate opens.
    private final class HeldAreaName: CommunityAreaNaming {
        private let gate: AsyncGate

        init(gate: AsyncGate) { self.gate = gate }

        func name(for _: CommunitySearchArea) async -> String? {
            await gate.wait()
            return "Esztergom"
        }
    }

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

    /// The list of hikes the sheet draws, over `browser`.
    private func hikes(over browser: CommunityBrowser) throws -> MapSheetHikes {
        let container = try Fixture.modelContainer()
        let defaults = try #require(UserDefaults(suiteName: "CommunityListIsolationTests-\(UUID().uuidString)"))
        return MapSheetHikes(
            searchText: "",
            isSearchFocused: false,
            isCompact: false,
            completer: SearchCompleter(),
            recorder: HikeRecorder(container: container, automaticallyRecovers: false),
            walkSession: TrailWalkSession(context: ModelContext(container)),
            community: browser,
            review: CommunityReviewQueue(transport: nil),
            settings: StoredSettings(defaults: defaults),
            history: ShownHistory(),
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

        let gate = AsyncGate()
        transport.beforeListingsReturn = { await gate.wait() }
        transport.listingsResult = .failure(.unreachable)
        browser.searchVisibleArea()
        await settleDelegateHop(until: "the heading sees the search start") { heading.count == 1 }

        await gate.open()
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
        let gate = AsyncGate()
        let names = HeldAreaName(gate: gate)
        let browser = CommunityBrowser(transport: transport, blockList: .scratch(), areaNames: names)
        browser.regionDidSettle(Self.region())
        browser.startBrowsing()
        await settleRequests(of: browser)
        #expect(browser.areaName == nil, "precondition: the rows landed before their name")

        let sheet = try hikes(over: browser)
        let list = ObservationCounter { _ = sheet.communityList }
        let heading = ObservationCounter { _ = CommunityAnswerHeading(browser: browser).body }

        await gate.open()
        await settleDelegateHop(until: "the heading sees the name") { heading.count == 1 }
        #expect(browser.areaName == "Esztergom")

        await list.settle()
        #expect(list.count == 0, "a name is the heading's business")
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
