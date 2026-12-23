//
//  RouteAppearanceIsolationTests.swift
//  OpenHikesTests
//
//  A hike's `tint` and `routeWidth` are on the SwiftData `@Model`, and a
//  `ColorPicker` or `Slider` drag writes them continuously. Read by
//  `OpenHikesView.body`, every sample would re-run the root view and the whole
//  sheet. They travel through `RouteStyle`, which the map coordinator observes
//  directly. So the root view must not wake on a drag, and the map must still
//  be told.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@Suite("Route appearance isolation")
struct RouteAppearanceIsolationTests {
    /// Observes what `OpenHikesView.body` reads of the selected hike, by the
    /// real call, so that a read added to `DisplayedRoute.forSelection` fails
    /// here.
    private func contentViewCounter(
        for hike: Hike,
        cache: DisplayedRouteCoordinateCache
    ) -> ObservationCounter {
        ObservationCounter { _ = DisplayedRoute.forSelection(hike, cache: cache) }
    }

    /// Dragging the line-width slider from 3 pt to 12 pt is nine writes. None
    /// of them is the root view's business: the map restyles its existing
    /// renderer from `RouteStyle`, and rebuilding the sheet would deliver
    /// nothing the map didn't already have.
    @Test("dragging the width slider doesn't invalidate the root view")
    func widthDragIsIsolatedFromTheRootView() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let cache = DisplayedRouteCoordinateCache()
        let style = RouteStyle()
        style.follow(hike)

        let rootView = contentViewCounter(for: hike, cache: cache)
        let map = ObservationCounter { _ = style.width }
        await rootView.settle()

        for width in stride(from: 4.0, through: 12.0, by: 1.0) {
            hike.routeWidth = width
            await rootView.settle()
        }

        #expect(rootView.count == 0, "the map restyles itself; the sheet has no part in it")
        #expect(map.count == 9, "…but every step must still reach the map")
        #expect(style.width == 12)
    }

    /// The picker writes on every touch sample, where the slider writes on
    /// whole steps.
    @Test("dragging the colour picker doesn't invalidate the root view")
    func tintDragIsIsolatedFromTheRootView() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let cache = DisplayedRouteCoordinateCache()
        let style = RouteStyle()
        style.follow(hike)

        let rootView = contentViewCounter(for: hike, cache: cache)
        let map = ObservationCounter { _ = style.tint }
        await rootView.settle()

        for step in 0..<10 {
            hike.tintHex = String(format: "#%02X8040FF", step * 20)
            await rootView.settle()
        }

        #expect(rootView.count == 0)
        #expect(map.count == 10)
        #expect(style.tint == hike.tint)
    }

    /// The half that has to keep working whatever else changes: the drawn
    /// route's identity is what tells the map to rebuild its polyline, and a
    /// new selection must still reach it.
    @Test("a new selection still reaches the map")
    func selectionStillInvalidates() async throws {
        let context = try Fixture.modelContext()
        let first = Fixture.hike(in: context, title: "First")
        let second = Fixture.hike(in: context, title: "Second")
        let cache = DisplayedRouteCoordinateCache()

        cache.prepare(for: first)
        await cache.preparation?.value
        let a = try #require(DisplayedRoute.forSelection(first, cache: cache))
        // Asked again with nothing written, the same hike is the same route,
        // so an unrelated body pass is not a redraw. (Coming back to `first`
        // after `second` projects it again, which is a redraw the map needs
        // anyway: it is drawing `second` by then.)
        #expect(a == DisplayedRoute.forSelection(first, cache: cache))

        cache.prepare(for: second)
        await cache.preparation?.value
        let b = try #require(DisplayedRoute.forSelection(second, cache: cache))
        #expect(a != b)
        #expect(DisplayedRoute.forSelection(nil, cache: cache) == nil)
    }

    /// The line pattern travels the same road as the colour and the width, and
    /// for the same reason: the map restyles its existing renderer from
    /// `RouteStyle`, so picking a pattern must not rebuild the sheet that the
    /// picker is sitting in.
    @Test("picking a line pattern doesn't invalidate the root view")
    func patternChangeIsIsolatedFromTheRootView() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let cache = DisplayedRouteCoordinateCache()
        let style = RouteStyle()
        style.follow(hike)

        let rootView = contentViewCounter(for: hike, cache: cache)
        let map = ObservationCounter { _ = style.pattern }
        await rootView.settle()

        for pattern in [RouteLinePattern.solid, .dashed, .dotted, .arrowheads] {
            hike.routeLinePattern = pattern
            await rootView.settle()
        }

        #expect(rootView.count == 0, "the map restyles itself; the sheet has no part in it")
        #expect(map.count == 4, "…but every choice must still reach the map")
        #expect(style.pattern == .arrowheads)
    }
}
