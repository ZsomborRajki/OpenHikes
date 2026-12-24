//
//  SheetQueryIsolationTests.swift
//  OpenHikesTests
//
//  `MapSheetHikes` holds the sheet's broad `@Query`, and its parent `MapSheet`
//  is the `NavigationStack` the hike's screen is pushed into. Unlike
//  `@Observable`, `@Query` has no per-property granularity, so a write to any
//  `Hike` field invalidates every view holding one. Measured on a hosted
//  hierarchy, because that is SwiftData's answer and not the app's.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

/// The shape `MapSheet` had: the query and the chrome in one body, so anything
/// that invalidates the query re-runs all of it.
private struct BroadQueryProbe: View {
    let counter: BodyCounter
    @Query(sort: \Hike.date, order: .reverse) private var hikes: [Hike]

    var body: some View {
        counter.record()
        return Text(verbatim: "\(hikes.count)")
    }
}

/// The shape it has now: the query lives in a leaf, and the parent — standing
/// in for the search field, the settings button and the navigation stack —
/// holds none of it.
private struct NarrowQueryProbe: View {
    let outerCounter: BodyCounter
    let innerCounter: BodyCounter

    var body: some View {
        outerCounter.record()
        return VStack {
            Text(verbatim: "chrome")
            BroadQueryProbe(counter: innerCounter)
        }
    }
}

@MainActor
@Suite("Sheet query isolation")
struct SheetQueryIsolationTests {
    /// The widths a drag writes, one touch at a time.
    private static let dragged = Array(stride(from: 3.0, through: 8.0, by: 1.0))

    /// Writes each width and waits for the pass `counter` is charged for it,
    /// so that no two writes are folded into one.
    private func drag(_ hike: Hike, in window: HostedWindow, charging counter: BodyCounter) async {
        for width in Self.dragged {
            let before = counter.count
            hike.routeWidth = width
            await window.settle(until: "the query's view re-ran for a width of \(width)") {
                counter.count > before
            }
        }
    }

    /// A slider drag in the hike's screen writes `routeWidth` at touch
    /// frequency.
    @Test("a write to an unrendered field still invalidates a broad query")
    func unrelatedWritesInvalidateTheQuery() async throws {
        let container = try Fixture.modelContainer()
        let hike = Fixture.hike(in: container.mainContext)
        let counter = BodyCounter()
        let window = try HostedWindow(BroadQueryProbe(counter: counter).modelContainer(container))
        defer { window.dismiss() }
        await window.settle(until: "the query drew the hike") { counter.count > 0 }

        let before = counter.count
        #expect(before > 0, "precondition: the probe rendered at all")

        await drag(hike, in: window, charging: counter)

        #expect(
            counter.count >= before + Self.dragged.count,
            "SwiftData has no per-property granularity: this is the cost the sheet used to pay"
        )
    }

    @Test("a query held in a leaf leaves the surrounding chrome alone")
    func narrowingTheQueryProtectsTheParent() async throws {
        let container = try Fixture.modelContainer()
        let hike = Fixture.hike(in: container.mainContext)
        let outer = BodyCounter()
        let inner = BodyCounter()
        let window = try HostedWindow(
            NarrowQueryProbe(outerCounter: outer, innerCounter: inner).modelContainer(container)
        )
        defer { window.dismiss() }
        await window.settle(until: "the query drew the hike") { inner.count > 0 }

        let outerBefore = outer.count
        let innerBefore = inner.count

        await drag(hike, in: window, charging: inner)

        #expect(
            inner.count >= innerBefore + Self.dragged.count,
            "precondition: the writes really did invalidate the query"
        )
        #expect(
            outer.count == outerBefore,
            "the parent reads no hike, so a hike write must not re-evaluate it"
        )
    }

    /// A `@Query` is a stored property, so where it is declared is a fact
    /// about the type, and decides which subtree SwiftData invalidates. One
    /// added to the sheet's chrome fails here, and does not quietly cost a
    /// body pass per touch.
    @Test("the query lives in the leaf, not in the sheet's chrome")
    func onlyTheLeafDeclaresTheQuery() throws {
        let container = try Fixture.modelContainer()
        let sheet = MapSheet(
            selectedHike: .constant(nil),
            presentation: SheetPresentation(detent: .large),
            highlight: RouteHighlight(),
            walkHighlight: WalkHighlight(),
            mapController: MapController(),
            photoCapture: PhotoCaptureController(),
            photoPins: PhotoMapPinController(),
            placePins: TrailPlacePinController(),
            trailMaker: TrailDraftController()
        )
        #expect(
            !declaresQuery(sheet),
            "the sheet is the navigation stack the detail view's sliders write from"
        )

        let defaults = Scratch.defaults()
        let leaf = MapSheetHikes(
            searchText: "",
            isSearchFocused: false,
            isCompact: false,
            completer: SearchCompleter(),
            recorder: HikeRecorder(container: container, automaticallyRecovers: false),
            walkSession: TrailWalkSession(context: ModelContext(container)),
            community: CommunityBrowser(transport: nil, blockList: .scratch()),
            review: CommunityReviewQueue(transport: nil),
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
        #expect(declaresQuery(leaf), "and it is the leaf that pays for it")
    }

    /// Names the property wrappers a view stores. `@Query` is one of them, so
    /// its presence is visible without rendering anything.
    private func declaresQuery(_ view: some View) -> Bool {
        Mirror(reflecting: view).children.contains { child in
            String(describing: type(of: child.value)).hasPrefix("Query<")
        }
    }
}
