//
//  WalkHighlightSegmentTests.swift
//  OpenHikesTests
//
//  *Show on Map* turns a finished walk's covered distances into stretches of
//  the drawn route. The ends of a covered range almost never land on a track
//  point, and snapped to the nearest one, a stretch of a sparse recording would
//  show a hundred meters as walked that were not.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Walk highlight segments")
struct WalkHighlightSegmentTests {
    /// The ridge fixture runs due north at one longitude, so a point's latitude
    /// says how far along it is.
    private let profile = RouteProfile(route: Fixture.ridgeRoute)

    private var routeLength: Double {
        profile.distances.last ?? 0
    }

    // MARK: The ends

    @Test("a stretch starts and stops where the coverage did")
    func endsAreInterpolatedOntoTheRoute() async throws {
        let lower = routeLength * 0.3
        let upper = routeLength * 0.7
        let segments = await WalkHighlight.segments(covering: [lower...upper], along: profile)

        let stretch = try #require(segments.first)
        let expectedStart = try #require(profile.coordinate(atDistance: lower))
        let expectedEnd = try #require(profile.coordinate(atDistance: upper))
        let drawnStart = try #require(stretch.first)
        let drawnEnd = try #require(stretch.last)

        #expect(drawnStart.latitude.isApproximatelyEqual(to: expectedStart.latitude, absoluteTolerance: 1e-9))
        #expect(drawnEnd.latitude.isApproximatelyEqual(to: expectedEnd.latitude, absoluteTolerance: 1e-9))
        // With a track point at either end, a snapped stretch would pass too.
        #expect(!profile.distances.contains(lower))
        #expect(!profile.distances.contains(upper))
    }

    @Test("every route point inside the range is kept, in order")
    func interiorPointsSurviveInOrder() async throws {
        let segments = await WalkHighlight.segments(
            covering: [0...routeLength],
            along: profile
        )
        let stretch = try #require(segments.first)

        // Both interpolated ends land on the route's own first and last points,
        // so a whole-route range adds none.
        #expect(stretch.count == profile.coordinates.count)
        let first = try #require(stretch.first)
        let last = try #require(stretch.last)
        #expect(first.latitude == profile.coordinates.first?.latitude)
        #expect(last.latitude == profile.coordinates.last?.latitude)

        let latitudes = stretch.map(\.latitude)
        #expect(latitudes == latitudes.sorted(), "the ridge climbs north throughout")
    }

    /// The gap is trail the walk did not cover.
    @Test("each covered range becomes its own stretch")
    func rangesStaySeparate() async throws {
        let segments = await WalkHighlight.segments(
            covering: [0...(routeLength * 0.2), (routeLength * 0.8)...routeLength],
            along: profile
        )

        #expect(segments.count == 2)
        let firstEnd = try #require(segments.first?.last)
        let secondStart = try #require(segments.last?.first)
        #expect(firstEnd.latitude < secondStart.latitude)
    }

    // MARK: What is not drawn

    /// A hiker who stopped leaves a range with no length. As a one-point polyline
    /// it would draw nothing and still cost an overlay.
    @Test("an empty range draws nothing")
    func zeroLengthRangesAreDropped() async {
        let point = routeLength / 2
        let segments = await WalkHighlight.segments(covering: [point...point], along: profile)
        #expect(segments.isEmpty)
    }

    /// A walk shown against a hike whose track never loaded.
    @Test("a route with no points draws nothing")
    func emptyProfileDrawsNothing() async {
        let empty = RouteProfile(route: [])
        let segments = await WalkHighlight.segments(covering: [0...100], along: empty)
        #expect(segments.isEmpty)
    }

    @Test("no coverage draws nothing")
    func noRangesDrawNothing() async {
        let segments = await WalkHighlight.segments(covering: [], along: profile)
        #expect(segments.isEmpty)
    }

    // MARK: The revision the map watches

    @Test("showing stretches bumps the revision the map observes")
    @MainActor
    func showingBumpsRevision() async {
        let highlight = WalkHighlight()
        let segments = await WalkHighlight.segments(
            covering: [0...(routeLength / 2)],
            along: profile
        )

        highlight.show(segments)

        #expect(highlight.revision == 1)
        #expect(highlight.segments.count == segments.count)
    }

    /// Or a change of selection would leave the previous hike's stretches drawn.
    @Test("clearing drawn stretches bumps the revision")
    @MainActor
    func clearingBumpsRevision() async {
        let highlight = WalkHighlight()
        highlight.show(await WalkHighlight.segments(covering: [0...routeLength], along: profile))

        highlight.clear()

        #expect(highlight.segments.isEmpty)
        #expect(highlight.revision == 2)
    }

    /// Or every change of selection would wake the map for nothing.
    @Test("clearing nothing leaves the map alone")
    @MainActor
    func clearingWhenEmptyIsInert() {
        let highlight = WalkHighlight()
        highlight.clear()
        #expect(highlight.revision == 0)
    }

    // MARK: Whose stretches they are

    @Test("a summary that goes takes its own stretches off the map")
    @MainActor
    func aSummaryTakesItsOwnStretchesWithIt() async {
        let highlight = WalkHighlight()
        let shown = highlight.show(await WalkHighlight.segments(covering: [0...routeLength], along: profile))

        highlight.clear(shownAt: shown)

        #expect(highlight.segments.isEmpty)
    }

    /// See ``WalkHighlight/clear(shownAt:)``.
    @Test("and leaves the stretches a summary still on screen has drawn since")
    @MainActor
    func aSummaryLeavesAnothersStretches() async {
        let highlight = WalkHighlight()
        let segments = await WalkHighlight.segments(covering: [0...routeLength], along: profile)
        let first = highlight.show(segments)
        let second = highlight.show(segments)

        highlight.clear(shownAt: first)
        #expect(highlight.segments.count == segments.count, "the newer summary's stretches stay")
        #expect(highlight.revision == second)

        highlight.clear(shownAt: nil)
        #expect(highlight.segments.count == segments.count, "a summary that drew nothing clears nothing")
    }
}
