//
//  SheetQueryIsolationTests.swift
//  OpenHikesTests
//
//  `MapSheetHikes` holds the sheet's broad `@Query` — every `Hike`, sorted by
//  date — and its parent `MapSheet` is the `NavigationStack` the hike detail
//  view is pushed into. That puts a SwiftData query and a colour/width slider
//  in the same live hierarchy, which is worth measuring rather than assuming:
//  unlike `@Observable`, `@Query` has no per-property granularity, so a write
//  to any `Hike` field invalidates every view holding one.
//
//  Measured on a real hosted hierarchy rather than reasoned about, because the
//  answer is SwiftData's rather than this app's, and the fix (which subtree
//  holds the query) only pays for itself if the premise is true.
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

    /// The premise. A slider drag in the hike detail view writes `routeWidth`
    /// at touch frequency, and nothing renders it here — but the query has no
    /// way to know that.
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

    /// And the fix: the same writes, against a hierarchy where only the leaf
    /// holds the query. The chrome around it is evaluated once and stays that
    /// way — which is what `MapSheet` now looks like.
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

    /// The structural half, on the real views rather than on probes.
    ///
    /// A `@Query` is a stored property, so where it is declared is a fact
    /// about the type — and it is the only fact that decides which subtree
    /// SwiftData invalidates. Checking it here means re-adding one to the
    /// sheet's chrome fails a test rather than quietly costing a body pass per
    /// touch, which is exactly the sort of regression that is invisible until
    /// someone profiles a slider drag.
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

        let defaults = try #require(UserDefaults(suiteName: "SheetQueryIsolationTests-\(UUID().uuidString)"))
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
