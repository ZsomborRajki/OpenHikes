//
//  HikeLineSketchTests.swift
//  OpenHikesTests
//
//  A hike's line as its row draws it: the outline the map keeps, fitted into
//  a unit square once, and laid into the row's tile from there. See
//  `HikeLineSketch.swift`.
//
//  The fit is the share card's, held to its own figures by
//  `WalkShareRouteShapeTests`. What is held here is what the row adds: an
//  outline's runs go in as runs, so a pause stays a gap, a weave narrower
//  than the row's line is taken out, and the square is laid into a tile by
//  its shorter side.
//

import CoreGraphics
import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Hike line sketch")
struct HikeLineSketchTests {
    private static let tolerance = 1e-6
    private static let south = 47.60
    private static let north = 47.62
    private static let west = 12.90
    /// East of ``west`` by half the line's height on the ground: a degree of
    /// longitude is a degree of latitude times the cosine of the latitude.
    private static let east = west + (north - south) / 2 / cos((south + north) / 2 * .pi / 180)

    /// North along the west edge, then east along the north one: twice as
    /// tall as it is wide.
    private static let corner = [
        CLLocationCoordinate2D(latitude: south, longitude: west),
        CLLocationCoordinate2D(latitude: north, longitude: west),
        CLLocationCoordinate2D(latitude: north, longitude: east),
    ]

    private static func expectPoint(_ point: CGPoint?, x: Double, y: Double, _ comment: Comment? = nil) {
        guard let point else {
            Issue.record("no point where one was expected")
            return
        }
        #expect(Double(point.x).isApproximatelyEqual(to: x, absoluteTolerance: tolerance), comment)
        #expect(Double(point.y).isApproximatelyEqual(to: y, absoluteTolerance: tolerance), comment)
    }

    @Test("the longer side spans the square, the shorter is centred, and north is up")
    func theLineIsFittedToTheSquare() throws {
        let sketch = HikeLineSketch(outline: [Self.corner])

        let run = try #require(sketch.runs.first)
        #expect(sketch.runs.count == 1)
        #expect(run.count == 3)
        Self.expectPoint(run[0], x: 0.25, y: 1, "the south-west end")
        Self.expectPoint(run[1], x: 0.25, y: 0, "the north-west corner")
        Self.expectPoint(run[2], x: 0.75, y: 0, "the north-east end")
        Self.expectPoint(sketch.start, x: 0.25, y: 1, "the dot is where the walk began")
    }

    @Test("a walk taken in two pieces is two lines, with nothing drawn across the pause")
    func aPauseStaysAGap() {
        let first = Array(Self.corner.prefix(2))
        let second = [
            CLLocationCoordinate2D(latitude: Self.north, longitude: Self.east),
            CLLocationCoordinate2D(latitude: Self.south, longitude: Self.east),
        ]

        let sketch = HikeLineSketch(outline: [first, second])

        #expect(sketch.runs.map(\.count) == [2, 2])
        // One square for both, so the pieces stand where the ground puts them.
        Self.expectPoint(sketch.runs.first?.last, x: 0.25, y: 0)
        Self.expectPoint(sketch.runs.last?.first, x: 0.75, y: 0)
        Self.expectPoint(sketch.runs.last?.last, x: 0.75, y: 1)
    }

    /// A shared hike's line has not been through the library, so it is
    /// thinned and cut on its way in, by the library's own rule.
    @Test("a stored line is cut at its pauses and fitted as the library's outline of it is")
    func aStoredLineIsFittedAsItsOutlineIs() {
        let route = [
            RouteCoordinate(latitude: Self.south, longitude: Self.west),
            RouteCoordinate(latitude: Self.north, longitude: Self.west),
            RouteCoordinate(latitude: Self.north, longitude: Self.east, boundary: .paused),
            RouteCoordinate(latitude: Self.south, longitude: Self.east),
        ]

        let sketch = HikeLineSketch(route: route)

        #expect(sketch == HikeLineSketch(outline: LibraryLineOutline.runs(of: route)))
        #expect(sketch.runs.map(\.count) == [2, 2], "two walked pieces, and nothing across the pause")
    }

    @Test("a run of one point is no line, and an outline with none has no sketch to draw")
    func whatIsNoLineIsLeftOut() {
        let lone = [CLLocationCoordinate2D(latitude: 47.7, longitude: 13.2)]

        let sketch = HikeLineSketch(outline: [lone, Self.corner])
        let empty = HikeLineSketch(outline: [])

        #expect(sketch.runs.count == 1)
        // The lone point is not fitted either: the line still spans the square.
        Self.expectPoint(sketch.runs.first?.first, x: 0.25, y: 1)
        #expect(empty.runs.isEmpty)
        #expect(empty.start == nil)
    }

    /// The outline is thinned for the map. A row draws it a few lines
    /// across, where a weave narrower than the line only thickens it.
    @Test("a weave narrower than the row's line is taken out, and a bend wider than it is kept")
    func aWeaveIsTakenOutAndABendIsKept() {
        let slight = HikeLineSketch.tolerance / 2
        let wide = HikeLineSketch.tolerance * 4
        let weave = [
            CGPoint(x: 0, y: 0.5), CGPoint(x: 0.25, y: 0.5 + slight), CGPoint(x: 0.5, y: 0.5 - slight),
            CGPoint(x: 0.75, y: 0.5 + slight), CGPoint(x: 1, y: 0.5),
        ]
        let bend = [CGPoint(x: 0, y: 0.5), CGPoint(x: 0.5, y: 0.5 + wide), CGPoint(x: 1, y: 0.5)]

        #expect(HikeLineSketch.simplified(weave) == [weave[0], weave[4]], "the line between its two ends")
        #expect(HikeLineSketch.simplified(bend) == bend)
    }

    /// Their two ends are one point, or nearly, so nothing can be measured
    /// from the line through them.
    @Test("a loop and a walk there and back keep their shape, though their ends meet")
    func aClosedLineKeepsItsShape() {
        let loop = [
            CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0, y: 0.5),
            CGPoint(x: 0.5, y: 0),
        ]
        let thereAndBack = [
            CGPoint(x: 0, y: 0.5), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5),
        ]

        #expect(HikeLineSketch.simplified(loop) == loop)
        #expect(
            HikeLineSketch.simplified(thereAndBack) == [thereAndBack[0], thereAndBack[2], thereAndBack[3]],
            "the turnaround is kept, and the point on the way to it is not"
        )
    }

    @Test("the square is laid into the middle of a tile, by the tile's shorter side")
    func theSquareIsLaidIntoATile() {
        let sketch = HikeLineSketch(outline: [Self.corner])
        let tile = CGRect(x: 10, y: 20, width: 100, height: 40)

        Self.expectPoint(sketch.place(.zero, in: tile), x: 40, y: 20)
        Self.expectPoint(sketch.place(CGPoint(x: 0.5, y: 0.5), in: tile), x: 60, y: 40)
        Self.expectPoint(sketch.place(CGPoint(x: 1, y: 1), in: tile), x: 80, y: 60)

        let drawn = sketch.path(in: tile).boundingBoxOfPath
        Self.expectPoint(drawn.origin, x: 50, y: 20, "the line's own west and north edges")
        #expect(Double(drawn.width).isApproximatelyEqual(to: 20, absoluteTolerance: Self.tolerance))
        #expect(Double(drawn.height).isApproximatelyEqual(to: 40, absoluteTolerance: Self.tolerance))
    }
}
