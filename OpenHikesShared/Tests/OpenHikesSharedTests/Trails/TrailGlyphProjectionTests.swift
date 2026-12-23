//
//  TrailGlyphProjectionTests.swift
//  OpenHikesSharedTests
//
//  `TrailGlyphView.project` is the widget's whole drawing where no basemap has
//  rendered, and a `Canvas` cannot be asked afterwards where it put the line.
//

import Foundation
@testable import OpenHikesShared
import RealModule
import SwiftUI
import Testing

@MainActor
@Suite("Trail glyph projection")
struct TrailGlyphProjectionTests {
    typealias Coordinate = SharedTrailSnapshot.CodableCoordinate

    /// Bigger than any rounding this arithmetic does.
    private static let tolerance = 1e-6

    private static let size = CGSize(width: 100, height: 100)
    private static let inset: CGFloat = 6

    private func project(
        _ polyline: [Coordinate],
        liveFix: Coordinate? = nil,
        into size: CGSize = Self.size,
        inset: CGFloat = Self.inset
    ) -> TrailGlyphView.Projected? {
        TrailGlyphView.project(polyline: polyline, liveFix: liveFix, into: size, inset: inset)
    }

    private func bounds(of points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Degenerate input

    @Test("an empty route projects to nothing at all")
    func emptyRouteIsNil() {
        #expect(project([]) == nil)
    }

    /// The degenerate shapes the floors exist for. A NaN would propagate
    /// silently into `Path.addLines` and leave a blank glyph.
    @Test(
        "no degenerate route can produce a coordinate that isn't a number",
        arguments: [
            [Coordinate(latitude: 47.6, longitude: 12.8)],
            Array(repeating: Coordinate(latitude: 47.6, longitude: 12.8), count: 5),
            [Coordinate(latitude: 47.6, longitude: 12.8), Coordinate(latitude: 47.7, longitude: 12.8)],
            [Coordinate(latitude: 47.6, longitude: 12.8), Coordinate(latitude: 47.6, longitude: 12.9)],
            [Coordinate(latitude: 89.999, longitude: 0), Coordinate(latitude: 89.999, longitude: 179)],
            [Coordinate(latitude: -89.999, longitude: -179), Coordinate(latitude: 89.999, longitude: 179)],
        ]
    )
    func degenerateRoutesStayFinite(polyline: [Coordinate]) throws {
        let projected = try #require(project(polyline, liveFix: polyline.first))
        for point in projected.points {
            #expect(point.x.isFinite && point.y.isFinite)
        }
        let liveFixPoint = try #require(projected.liveFixPoint)
        #expect(liveFixPoint.x.isFinite && liveFixPoint.y.isFinite)
    }

    /// A hiker standing still: every fix is the same coordinate.
    @Test("a route with no extent is drawn in the middle, not in a corner")
    func stationaryRouteIsCentered() throws {
        let stationary = Array(repeating: Coordinate(latitude: 47.6, longitude: 12.8), count: 4)

        let projected = try #require(project(stationary))

        for point in projected.points {
            #expect(point.x.isApproximatelyEqual(to: Self.size.width / 2, absoluteTolerance: Self.tolerance))
            #expect(point.y.isApproximatelyEqual(to: Self.size.height / 2, absoluteTolerance: Self.tolerance))
        }
    }

    @Test("a single point is treated as a route with no extent")
    func singlePointIsCentered() throws {
        let projected = try #require(project([Coordinate(latitude: 0, longitude: 0)]))

        let point = try #require(projected.points.first)
        #expect(point.x.isApproximatelyEqual(to: Self.size.width / 2, absoluteTolerance: Self.tolerance))
        #expect(point.y.isApproximatelyEqual(to: Self.size.height / 2, absoluteTolerance: Self.tolerance))
    }

    // MARK: - The fit

    /// The height it is *not* limited by has to stay centred, which a test of
    /// the constraining axis alone would miss.
    @Test("a wide route fills the width and stays centred in the height")
    func wideRouteIsWidthLimited() throws {
        let wide = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0.1, longitude: 1),
        ]

        let projected = try #require(project(wide))
        let box = bounds(of: projected.points)

        #expect(box.width.isApproximatelyEqual(to: Self.size.width - Self.inset * 2, absoluteTolerance: Self.tolerance))
        #expect(box.height < box.width)
        #expect(box.midX.isApproximatelyEqual(to: Self.size.width / 2, absoluteTolerance: Self.tolerance))
        #expect(box.midY.isApproximatelyEqual(to: Self.size.height / 2, absoluteTolerance: Self.tolerance))
        #expect(box.minX.isApproximatelyEqual(to: Self.inset, absoluteTolerance: Self.tolerance))
    }

    @Test("a tall route fills the height and stays centred in the width")
    func tallRouteIsHeightLimited() throws {
        let tall = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 1, longitude: 0.1),
        ]

        let projected = try #require(project(tall))
        let box = bounds(of: projected.points)

        #expect(
            box.height.isApproximatelyEqual(to: Self.size.height - Self.inset * 2, absoluteTolerance: Self.tolerance)
        )
        #expect(box.width < box.height)
        #expect(box.midX.isApproximatelyEqual(to: Self.size.width / 2, absoluteTolerance: Self.tolerance))
        #expect(box.midY.isApproximatelyEqual(to: Self.size.height / 2, absoluteTolerance: Self.tolerance))
        #expect(box.minY.isApproximatelyEqual(to: Self.inset, absoluteTolerance: Self.tolerance))
    }

    /// Two different scales would still fill the frame and pass every bound
    /// above, while drawing a stretched route.
    @Test("the projection scales both axes by the same factor")
    func aspectRatioIsPreserved() throws {
        let route = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0.25, longitude: 1),
            Coordinate(latitude: 0.1, longitude: 0.4),
        ]

        let projected = try #require(project(route, into: CGSize(width: 200, height: 100)))
        let box = bounds(of: projected.points)

        // Recomputed here rather than taken from the function under test.
        let centerLat = 0.125
        let cosLat = cos(centerLat * .pi / 180)
        let flatWidth = 1 * cosLat
        let flatHeight = 0.25

        #expect(
            (box.width / box.height).isApproximatelyEqual(to: flatWidth / flatHeight, absoluteTolerance: Self.tolerance)
        )
    }

    /// Screen y grows downward and latitude grows north, so the northernmost
    /// fix has the *smallest* y.
    @Test("north is up and east is right")
    func orientationMatchesTheWorld() throws {
        let southWest = Coordinate(latitude: 47.5, longitude: 12.7)
        let northEast = Coordinate(latitude: 47.6, longitude: 12.8)

        let projected = try #require(project([southWest, northEast]))
        let first = try #require(projected.points.first)
        let last = try #require(projected.points.last)

        #expect(last.y < first.y, "the northern fix is nearer the top")
        #expect(last.x > first.x, "the eastern fix is nearer the right")
    }

    @Test("an inset of zero lets the route touch the frame")
    func zeroInsetFillsTheFrame() throws {
        let route = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 1, longitude: 1),
        ]

        let projected = try #require(project(route, inset: 0))
        let box = bounds(of: projected.points)

        #expect(box.minY.isApproximatelyEqual(to: 0, absoluteTolerance: Self.tolerance))
        #expect(box.maxY.isApproximatelyEqual(to: Self.size.height, absoluteTolerance: Self.tolerance))
    }

    /// The available width and height floor at 1, or a large inset would invert
    /// the scale and turn the route inside out.
    @Test("an inset wider than the frame still projects a forward route")
    func oversizedInsetDoesNotInvert() throws {
        let route = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 1, longitude: 1),
        ]

        let projected = try #require(project(route, inset: 500))
        let first = try #require(projected.points.first)
        let last = try #require(projected.points.last)

        #expect(last.y < first.y)
        #expect(first.x.isFinite && last.x.isFinite)
    }

    // MARK: - The near-polar floor

    /// Two routes of one span come out congruent only if both are held to the
    /// floor.
    @Test("two routes past the cosine floor are projected identically")
    func nearPolarRoutesShareTheFlooredCosine() throws {
        let flooredLatitudes = [89.9, 89.0]
        #expect(
            flooredLatitudes.allSatisfy { cos($0 * .pi / 180) < TrailGlyphView.minCosLat },
            "precondition: both centres are past the floor"
        )

        let projections = try flooredLatitudes.map { center in
            try #require(
                project([
                    Coordinate(latitude: center - 0.01, longitude: 0),
                    Coordinate(latitude: center + 0.01, longitude: 0.05),
                ])
            ).points
        }

        let first = try #require(projections.first)
        let second = try #require(projections.last)
        for (lhs, rhs) in zip(first, second) {
            #expect(lhs.x.isApproximatelyEqual(to: rhs.x, absoluteTolerance: Self.tolerance))
            #expect(lhs.y.isApproximatelyEqual(to: rhs.y, absoluteTolerance: Self.tolerance))
        }
    }

    /// Without this, the test above would pass against a cosine hard-coded to
    /// the floor.
    @Test("below the floor the centre latitude still narrows the route")
    func temperateRoutesKeepTheirOwnCosine() throws {
        func aspect(centeredAt center: Double) throws -> Double {
            let projected = try #require(
                project([
                    Coordinate(latitude: center - 0.05, longitude: 0),
                    Coordinate(latitude: center + 0.05, longitude: 0.2),
                ])
            )
            let box = bounds(of: projected.points)
            return Double(box.width / box.height)
        }

        #expect(cos(60 * Double.pi / 180) > TrailGlyphView.minCosLat, "precondition: both are below the floor")

        // cos(60°) is exactly half cos(0°), so the same longitude span comes
        // out half as wide.
        let ratio = try aspect(centeredAt: 0) / aspect(centeredAt: 60)
        #expect(ratio.isApproximatelyEqual(to: 2, absoluteTolerance: 1e-3))
    }

    // MARK: - The live fix

    /// The dot and the line come from one transform. One recomputed from a
    /// bounding box that included the fix would put the hiker a few points off
    /// their own trail.
    @Test("a live fix on the route lands on the route")
    func liveFixSharesTheRouteTransform() throws {
        let route = [
            Coordinate(latitude: 47.5, longitude: 12.7),
            Coordinate(latitude: 47.6, longitude: 12.8),
            Coordinate(latitude: 47.55, longitude: 12.9),
        ]

        let projected = try #require(project(route, liveFix: route[1]))
        let fixPoint = try #require(projected.liveFixPoint)

        #expect(fixPoint.x.isApproximatelyEqual(to: projected.points[1].x, absoluteTolerance: Self.tolerance))
        #expect(fixPoint.y.isApproximatelyEqual(to: projected.points[1].y, absoluteTolerance: Self.tolerance))
    }

    /// The trail's shape must not change because a hiker wandered, and `Canvas`
    /// clips the dot.
    @Test("a live fix beyond the route projects outside the frame")
    func liveFixOutsideTheRouteIsNotFittedIn() throws {
        let route = [
            Coordinate(latitude: 47.5, longitude: 12.7),
            Coordinate(latitude: 47.6, longitude: 12.8),
        ]
        let strayed = Coordinate(latitude: 47.4, longitude: 12.6)

        let projected = try #require(project(route, liveFix: strayed))
        let fixPoint = try #require(projected.liveFixPoint)
        let box = bounds(of: projected.points)

        #expect(fixPoint.x < box.minX)
        #expect(fixPoint.y > box.maxY)
    }

    @Test("no live fix means no dot")
    func absentLiveFixProjectsToNothing() throws {
        let projected = try #require(
            project([
                Coordinate(latitude: 47.5, longitude: 12.7),
                Coordinate(latitude: 47.6, longitude: 12.8),
            ])
        )

        #expect(projected.liveFixPoint == nil)
    }

    // MARK: - The antimeridian

    /// Two short routes near Greenwich, one heading east and one west. The
    /// second point is on the far side of the meridian from the first.
    nonisolated private static let greenwichRoutes: [[Coordinate]] = [
        [
            Coordinate(latitude: 0, longitude: -0.01),
            Coordinate(latitude: 0.02, longitude: 0.01),
            Coordinate(latitude: 0.01, longitude: 0.015),
        ],
        [
            Coordinate(latitude: 0, longitude: 0.01),
            Coordinate(latitude: 0.02, longitude: -0.01),
            Coordinate(latitude: 0.01, longitude: -0.015),
        ],
    ]

    /// The same route turned half a world, every longitude back inside
    /// `-180...180` as a fix reports it, so the points either side of the line
    /// are numbered almost 360° apart.
    private static func acrossTheAntimeridian(_ route: [Coordinate]) -> [Coordinate] {
        route.map { coordinate in
            let turned = coordinate.longitude + 180
            return Coordinate(latitude: coordinate.latitude, longitude: turned > 180 ? turned - 360 : turned)
        }
    }

    /// Plain min/max on longitude reads 179.99° and -179.99° as opposite ends
    /// of the world, and fits a nearly 360° line, flattened and reversed.
    @Test("a route across the antimeridian is drawn as the same route anywhere else", arguments: greenwichRoutes)
    func antimeridianCrossingKeepsItsShape(greenwich: [Coordinate]) throws {
        let crossing = Self.acrossTheAntimeridian(greenwich)
        #expect(
            crossing[0].longitude.sign != crossing[1].longitude.sign,
            "precondition: the first two points are either side of the line"
        )

        let control = try #require(project(greenwich)).points
        let projected = try #require(project(crossing)).points

        #expect(projected.count == control.count)
        for (point, expected) in zip(projected, control) {
            #expect(point.x.isApproximatelyEqual(to: expected.x, absoluteTolerance: Self.tolerance))
            #expect(point.y.isApproximatelyEqual(to: expected.y, absoluteTolerance: Self.tolerance))
        }
    }

    /// Halfway along the crossing segment, because a fix that repeats a route
    /// coordinate would share whatever mistake the line was unwrapped with.
    /// Both spellings of that meridian name the same place.
    @Test(
        "a live fix on the antimeridian lands on the route",
        arguments: greenwichRoutes, [180.0, -180.0]
    )
    func antimeridianLiveFixLandsOnTheRoute(greenwich: [Coordinate], fixLongitude: Double) throws {
        let crossing = Self.acrossTheAntimeridian(greenwich)
        let midway = Coordinate(
            latitude: (crossing[0].latitude + crossing[1].latitude) / 2,
            longitude: fixLongitude
        )

        let projected = try #require(project(crossing, liveFix: midway))
        let fixPoint = try #require(projected.liveFixPoint)

        let expectedX = (projected.points[0].x + projected.points[1].x) / 2
        let expectedY = (projected.points[0].y + projected.points[1].y) / 2
        #expect(fixPoint.x.isApproximatelyEqual(to: expectedX, absoluteTolerance: Self.tolerance))
        #expect(fixPoint.y.isApproximatelyEqual(to: expectedY, absoluteTolerance: Self.tolerance))
    }

    // MARK: - Shape

    @Test("every coordinate is projected, in order")
    func everyCoordinateSurvives() throws {
        let route = (0..<12).map { index in
            Coordinate(latitude: 47.5 + Double(index) * 0.01, longitude: 12.7 + Double(index) * 0.02)
        }

        let projected = try #require(project(route))

        #expect(projected.points.count == route.count)
        // Monotonic in both axes, because the route is.
        #expect(zip(projected.points, projected.points.dropFirst()).allSatisfy { $0.x < $1.x })
        #expect(zip(projected.points, projected.points.dropFirst()).allSatisfy { $0.y > $1.y })
    }
}
