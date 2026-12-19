//
//  TrailStrokeMatcherTests.swift
//  OpenHikesTests
//
//  A line drawn with a finger, put onto the paths under it.
//
//  What a hiker would report and nobody could reproduce:
//
//  - **A stroke beside a path follows the path**, not the finger's wobble.
//  - **It takes no spur at a junction it passes.** A finger is as wide as
//    the junction, and the nearest path at each spot would draw the first
//    metres of every side path on the way.
//  - **It turns where the finger turned**, onto the side path and not on
//    along the ridge.
//  - **Where there is no path it stays where it was drawn**, and says so.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail stroke matcher")
struct TrailStrokeMatcherTests {
    private typealias Ground = TrailStrokeGround

    private static let south = Ground.ridgeLatitudes[0]
    private static let north = Ground.ridgeLatitudes[Ground.ridgeLatitudes.count - 1]
    /// Half a metre, in degrees of longitude here.
    private static let onTheLine = 0.5 / Ground.metersPerDegreeLongitude

    private static func isOnRidge(_ coordinate: RouteCoordinate) -> Bool {
        coordinate.longitude.isApproximatelyEqual(to: Ground.ridgeLongitude, absoluteTolerance: onTheLine)
    }

    // MARK: Following a path

    @Test("a stroke beside a path follows the path")
    func followsThePathBesideIt() throws {
        var index = Ground.index()
        let stroke = Ground.stroke(through: [
            Ground.onRidge(Self.south, eastMeters: 15),
            Ground.onRidge(47.7215, eastMeters: -12),
            Ground.onRidge(Self.north, eastMeters: 18),
        ])

        let pieces = TrailStrokeMatcher.match(stroke, using: &index)

        let piece = try #require(pieces.first)
        #expect(pieces.count == 1)
        #expect(piece.isMatched)
        #expect(piece.coordinates.allSatisfy(Self.isOnRidge), "the line left the ridge path")
        let first = try #require(piece.coordinates.first)
        let last = try #require(piece.coordinates.last)
        #expect(first.latitude.isApproximatelyEqual(to: Self.south, absoluteTolerance: 0.0001))
        #expect(last.latitude.isApproximatelyEqual(to: Self.north, absoluteTolerance: 0.0001))
        let ridgeMeters = (Self.north - Self.south) * RouteGeometry.metersPerDegreeLatitude
        #expect(piece.coordinates.lengthMeters.isApproximatelyEqual(to: ridgeMeters, absoluteTolerance: 15))
    }

    @Test("a stroke past a junction takes no spur along the side path")
    func takesNoSpurAtAJunction() throws {
        var index = Ground.index()
        // East of the ridge all the way, so at the junction the side path is
        // the nearer of the two.
        let stroke = Ground.stroke(through: [
            Ground.onRidge(Self.south, eastMeters: 20),
            Ground.onRidge(Self.north, eastMeters: 20),
        ])

        let piece = try #require(TrailStrokeMatcher.match(stroke, using: &index).first)

        #expect(piece.isMatched)
        #expect(piece.coordinates.allSatisfy(Self.isOnRidge), "the line went out along the side path")
        // Never back on itself either: north all the way.
        let latitudes = piece.coordinates.map(\.latitude)
        #expect(latitudes == latitudes.sorted())
    }

    @Test("a stroke that turns at a junction turns with it")
    func turnsWhereTheFingerTurned() throws {
        var index = Ground.index()
        let end = Ground.sideLongitudes[3]
        let stroke = Ground.stroke(through: [
            Ground.onRidge(Self.south, eastMeters: -10),
            Ground.onRidge(Ground.junctionLatitude, eastMeters: 5),
            Ground.onSide(end, northMeters: 12),
        ])

        let pieces = TrailStrokeMatcher.match(stroke, using: &index)

        let piece = try #require(pieces.first)
        #expect(pieces.count == 1)
        #expect(piece.isMatched)
        let last = try #require(piece.coordinates.last)
        #expect(last.longitude.isApproximatelyEqual(to: end, absoluteTolerance: 0.0002))
        #expect(last.latitude.isApproximatelyEqual(to: Ground.junctionLatitude, absoluteTolerance: 0.00001))
        // Through the junction itself, and no further north than it.
        #expect(piece.coordinates.contains { coordinate in
            coordinate.latitude == Ground.junctionLatitude && coordinate.longitude == Ground.ridgeLongitude
        })
        #expect(piece.coordinates.allSatisfy { $0.latitude <= Ground.junctionLatitude + 0.00001 })
    }

    /// The index a drawing is routed over makes a road cost more than its
    /// length, so the line keeps to the path while one is within reach.
    @Test("a stroke between a path and a road follows the path")
    func prefersThePathToTheRoadBesideIt() throws {
        var index = Ground.index(roadMetersEast: 30)
        // A little nearer the road than the path.
        let stroke = Ground.stroke(through: [
            Ground.onRidge(47.7190, eastMeters: 17),
            Ground.onRidge(47.7250, eastMeters: 17),
        ])

        let piece = try #require(TrailStrokeMatcher.match(stroke, using: &index).first)

        #expect(piece.isMatched)
        #expect(piece.coordinates.allSatisfy(Self.isOnRidge), "the line took the road")
    }

    @Test("a spot keeps one candidate a way, the nearest ways first")
    func keepsOneCandidateAWay() {
        let index = Ground.index()
        // Beside the junction: several segments of each path are in reach.
        let spot = Ground.onRidge(Ground.junctionLatitude, eastMeters: 30)

        let candidates = TrailStrokeMatcher.candidates(for: spot, within: 250, in: index)

        #expect(candidates.count == 2)
        let ways = candidates.map { index.edges[$0.edgeIndex].id.wayID }
        #expect(ways == [20, 10], "the side path runs under the spot, and the ridge 30 m west of it")
    }

    // MARK: Where there is no path

    @Test("a stroke far from every path is kept as it was drawn")
    func staysWhereThereIsNoPath() throws {
        var index = Ground.index()
        let spots = [
            Ground.onRidge(Self.south, eastMeters: -1500),
            Ground.onRidge(47.7220, eastMeters: -1900),
            Ground.onRidge(Self.north, eastMeters: -1500),
        ]

        let pieces = TrailStrokeMatcher.match(Ground.stroke(through: spots), using: &index)

        let piece = try #require(pieces.first)
        #expect(pieces.count == 1)
        #expect(!piece.isMatched)
        // The three points that are its shape, and none of the finger's.
        #expect(piece.coordinates.count == 3)
        #expect(piece.coordinates.first == RouteCoordinate(spots[0]))
        #expect(piece.coordinates.last == RouteCoordinate(spots[2]))
    }

    @Test("a stroke that leaves the path is matched as far as the path goes")
    func leavesThePathWhereTheFingerDid() throws {
        var index = Ground.index()
        let stroke = Ground.stroke(through: [
            Ground.onRidge(Self.south, eastMeters: 10),
            Ground.onRidge(47.7200, eastMeters: 10),
            Ground.onRidge(47.7205, eastMeters: -900),
        ])

        let pieces = TrailStrokeMatcher.match(stroke, using: &index)

        #expect(pieces.map(\.isMatched) == [true, false])
        let onPath = try #require(pieces.first)
        let offPath = try #require(pieces.last)
        #expect(onPath.coordinates.allSatisfy(Self.isOnRidge))
        #expect(onPath.coordinates.last == offPath.coordinates.first, "the two pieces do not meet")
        let end = try #require(offPath.coordinates.last)
        #expect(end.longitude < Ground.ridgeLongitude - 0.01)
    }

    @Test("a stroke nobody looked for a path under keeps only its shape")
    func looseStrokeKeepsItsShape() throws {
        // A zigzag of twenty corners, each well past the reach.
        let spots = (0...20).map { step in
            Ground.onRidge(Self.south + Double(step) * 0.002, eastMeters: step.isMultiple(of: 2) ? 0 : 400)
        }

        let piece = try #require(TrailStrokeMatcher.loose(Ground.stroke(through: spots)).first)

        #expect(!piece.isMatched)
        #expect(piece.coordinates.count <= TrailStrokeMatcher.maximumLoosePoints)
        #expect(piece.coordinates.first == RouteCoordinate(spots[0]))
        #expect(piece.coordinates.last == RouteCoordinate(spots[20]))
    }

    // MARK: Spurs

    @Test("a short way out and straight back is taken out, a long one kept")
    func removesOnlyShortSpurs() {
        let trunk = [47.7180, 47.7190, 47.7200].map { Ground.onRidge($0) }
        let short = Ground.onRidge(47.7190, eastMeters: 20)
        let long = Ground.onRidge(47.7190, eastMeters: 200)
        func line(out spur: CLLocationCoordinate2D) -> [CLLocationCoordinate2D] {
            [trunk[0], trunk[1], spur, trunk[1], trunk[2]]
        }

        let cleaned = TrailStrokeMatcher.withoutSpurs(line(out: short), shorterThan: 40)
        let kept = TrailStrokeMatcher.withoutSpurs(line(out: long), shorterThan: 40)

        let latitudes: [Double] = cleaned.map(\.latitude)
        let expected: [Double] = trunk.map(\.latitude)
        #expect(latitudes == expected)
        #expect(cleaned.allSatisfy { $0.longitude == Ground.ridgeLongitude })
        #expect(kept.count == 5, "a dead end walked to its end is a walk")
    }
}
