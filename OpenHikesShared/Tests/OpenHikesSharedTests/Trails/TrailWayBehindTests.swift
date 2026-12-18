//
//  TrailWayBehindTests.swift
//  OpenHikesSharedTests
//
//  Which part of a trail's line the widget draws as behind the hiker. Three
//  things have to hold for the bold line to end where the hiker's dot is and
//  on the side they came from: the payload says which way the walk is going,
//  the reading of it puts the right stretch behind, and the cut on the drawn
//  line meets the dot without jumping to another pass over the same ground.
//

import CoreGraphics
import Foundation
@testable import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail way behind")
struct TrailWayBehindTests {
    private static func snapshot(
        along distance: Double? = nil,
        direction: SharedTrailSnapshot.Walk.Direction? = nil,
        walking: Bool = false,
        length: Double = 4000
    ) -> SharedTrailSnapshot {
        SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Ridge Loop",
            tintHex: "#34C759",
            totalDistanceMeters: length,
            polyline: [.init(latitude: 47.63, longitude: 12.86), .init(latitude: 47.64, longitude: 12.87)],
            liveFix: distance.map { along in
                SharedTrailSnapshot.LiveFix(
                    coordinate: .init(latitude: 47.635, longitude: 12.865),
                    distanceAlongRouteMeters: along,
                    offRouteMeters: 3,
                    timestamp: Date(timeIntervalSince1970: 1_750_000_000)
                )
            },
            walk: walking || direction != nil
                ? SharedTrailSnapshot.Walk(
                    state: .active,
                    coveredFraction: 0.25,
                    furthestDistanceMeters: 3000,
                    activeSeconds: 1200,
                    startedAt: Date(timeIntervalSince1970: 1_750_000_000),
                    direction: direction
                )
                : nil
        )
    }

    private static func line(_ points: [(Double, Double)], pauses: [Int] = []) -> TrailStroke.Pieces {
        TrailStroke.Pieces(points: points.map { CGPoint(x: $0.0, y: $0.1) }, pauseIndices: pauses)
    }

    // MARK: The reading

    @Test("going for the end, the route up to the hiker is behind them")
    func towardsEnd() {
        let way = TrailWayBehind(position: 0.4, isTowardsStart: false)
        #expect(way.fractions == 0...0.4)
    }

    @Test("going back for the start, the route beyond the hiker is behind them")
    func towardsStart() {
        let way = TrailWayBehind(position: 0.4, isTowardsStart: true)
        #expect(way.fractions == 0.4...1)
    }

    @Test("a position off the route is held to its ends, and one that is no number reads as the start")
    func positionIsHeldToTheRoute() {
        #expect(TrailWayBehind(position: 1.6, isTowardsStart: false).position == 1)
        #expect(TrailWayBehind(position: -0.2, isTowardsStart: false).position == 0)
        #expect(TrailWayBehind(position: .nan, isTowardsStart: false).fractions == 0...0)
    }

    // MARK: The payload

    @Test("a trail nobody is on has nothing behind anybody")
    func noFixNoWayBehind() {
        #expect(Self.snapshot().wayBehind == nil)
        // A walk before its first match has no position either.
        #expect(Self.snapshot(walking: true).wayBehind == nil)
    }

    @Test("a follow with no walk reads as going for the route's end, as its distance left does")
    func followReadsTowardsEnd() throws {
        let snapshot = Self.snapshot(along: 1000)
        let way = try #require(snapshot.wayBehind)
        #expect(way == TrailWayBehind(position: 0.25, isTowardsStart: false))
        #expect(snapshot.remainingDistanceMeters == 3000)
    }

    @Test("a walk going back for the start has the route beyond it behind")
    func walkTowardsStart() throws {
        let way = try #require(Self.snapshot(along: 3000, direction: .towardsStart).wayBehind)
        #expect(way.fractions == 0.75...1)
    }

    @Test("a walk that has not said which way it goes reads as going for the end")
    func walkWithNoDirection() throws {
        let way = try #require(Self.snapshot(along: 3000, walking: true).wayBehind)
        #expect(way.fractions == 0...0.75)
    }

    @Test("a route of no length has no way behind")
    func noLengthNoWayBehind() {
        #expect(Self.snapshot(along: 0, length: 0).wayBehind == nil)
    }

    /// The widget reads what the last launch left in the App Group until the
    /// app runs again, so a walk a build wrote before the field existed has
    /// to decode, and read as going for the end.
    @Test("a walk written before the direction existed still decodes")
    func decodesWithoutADirection() throws {
        let walk = SharedTrailSnapshot.Walk(
            state: .active,
            coveredFraction: 0.5,
            furthestDistanceMeters: 2000,
            activeSeconds: 600,
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            direction: .towardsStart
        )
        let encoded = try JSONEncoder().encode(walk)
        #expect(try JSONDecoder().decode(SharedTrailSnapshot.Walk.self, from: encoded) == walk)

        var fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(fields["direction"] as? String == "towardsStart")
        fields["direction"] = nil
        let older = try JSONSerialization.data(withJSONObject: fields)
        #expect(try JSONDecoder().decode(SharedTrailSnapshot.Walk.self, from: older).direction == nil)
    }

    // MARK: The cut

    @Test("the line is cut where the position says, with no dot to meet")
    func cutAtThePosition() {
        let split = Self.line([(0, 0), (100, 0)])
            .split(at: TrailWayBehind(position: 0.4, isTowardsStart: false), near: nil)
        #expect(split.behind == [[.zero, CGPoint(x: 40, y: 0)]])
        #expect(split.ahead == [[CGPoint(x: 40, y: 0), CGPoint(x: 100, y: 0)]])
    }

    @Test("a walk going back for the start has the far side of the cut behind it")
    func cutTowardsStart() {
        let split = Self.line([(0, 0), (100, 0)])
            .split(at: TrailWayBehind(position: 0.4, isTowardsStart: true), near: nil)
        #expect(split.behind == [[CGPoint(x: 40, y: 0), CGPoint(x: 100, y: 0)]])
        #expect(split.ahead == [[.zero, CGPoint(x: 40, y: 0)]])
    }

    /// The decimated line is shorter than the route where it turns, so the
    /// same share of it can stop short of the hiker's dot.
    @Test("the cut moves to meet the hiker's dot nearby")
    func cutMeetsTheDot() {
        let split = Self.line([(0, 0), (100, 0)])
            .split(at: TrailWayBehind(position: 0.4, isTowardsStart: false), near: CGPoint(x: 46, y: 3))
        #expect(split.behind == [[.zero, CGPoint(x: 46, y: 0)]])
        #expect(split.ahead.first?.first == CGPoint(x: 46, y: 0))
    }

    @Test("a dot far from where the position says moves the cut no further than its reach")
    func cutIsHeldNearThePosition() {
        let split = Self.line([(0, 0), (100, 0)])
            .split(at: TrailWayBehind(position: 0.4, isTowardsStart: false), near: CGPoint(x: 90, y: 0))
        #expect(split.behind == [[.zero, CGPoint(x: 50, y: 0)]])
    }

    /// Out and back along the same ground: the dot is as near the way out as
    /// the way back, and only the position says which pass the hiker is on.
    @Test("on an out-and-back the cut stays on the pass the hiker is on")
    func cutKeepsToItsPass() {
        let line = Self.line([(0, 0), (100, 0), (0, 0)])
        let dot = CGPoint(x: 50, y: 0)

        let out = line.split(at: TrailWayBehind(position: 0.25, isTowardsStart: false), near: dot)
        #expect(out.behind == [[.zero, CGPoint(x: 50, y: 0)]])

        let back = line.split(at: TrailWayBehind(position: 0.75, isTowardsStart: false), near: dot)
        #expect(back.behind == [[.zero, CGPoint(x: 100, y: 0), CGPoint(x: 50, y: 0)]])
        #expect(back.ahead == [[CGPoint(x: 50, y: 0), .zero]])
    }

    /// A paused leg is no distance, so the position is a share of the walked
    /// runs alone, and the leg itself is neither behind nor ahead.
    /// A turnaround shorter than the cut's reach puts both passes inside it,
    /// with the dot on both: the way out comes first along the line, and
    /// taking it draws the loop at the top thin after the hiker walked it.
    @Test("a turnaround shorter than the cut's reach keeps the cut on the pass the position names")
    func cutKeepsToItsPassThroughAShortTurnaround() {
        let line = Self.line([(0, 0), (200, 0), (200, 8), (194, 8), (200, 0), (0, 0)])
        let dot = CGPoint(x: 195, y: 0)

        let back = line.split(at: TrailWayBehind(position: 229.0 / 424, isTowardsStart: false), near: dot)
        #expect(back.behind.first?.count == 6, "the way out and the loop are behind")
        #expect(back.ahead.first?.count == 2)
        #expect(back.ahead.first?.last == .zero)

        let out = line.split(at: TrailWayBehind(position: 195.0 / 424, isTowardsStart: false), near: dot)
        #expect(out.behind.first?.count == 2)
        #expect(out.ahead.first?.count == 6, "the loop and the way back are ahead")
    }

    /// Two passes a couple of points apart, as a decimated out-and-back
    /// draws them: the dot is seldom exactly as near the one as the other.
    @Test("a dot a point nearer the other pass does not move the cut onto it")
    func cutIgnoresANearerOtherPass() {
        let split = Self.line([(0, 0), (100, 0), (100, 2), (0, 2)])
            .split(at: TrailWayBehind(position: 107.0 / 202, isTowardsStart: false), near: CGPoint(x: 95, y: 0.8))
        #expect(split.behind.first?.count == 4)
        #expect(split.ahead.first?.count == 2)
        #expect(split.ahead.first?.first?.y == 2)
    }

    @Test("a paused leg is not length, and is cut into neither part")
    func pausedLegIsNotLength() {
        let line = Self.line([(0, 0), (50, 0), (50, 400), (100, 400)], pauses: [2])
        #expect(line.paused == [[CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 400)]])

        let halfway = line.split(at: TrailWayBehind(position: 0.5, isTowardsStart: false), near: nil)
        #expect(halfway.behind == [[.zero, CGPoint(x: 50, y: 0)]])
        #expect(halfway.ahead == [[CGPoint(x: 50, y: 400), CGPoint(x: 100, y: 400)]])

        let further = line.split(at: TrailWayBehind(position: 0.75, isTowardsStart: false), near: nil)
        #expect(further.behind == [
            [.zero, CGPoint(x: 50, y: 0)],
            [CGPoint(x: 50, y: 400), CGPoint(x: 75, y: 400)],
        ])
        #expect(further.ahead == [[CGPoint(x: 75, y: 400), CGPoint(x: 100, y: 400)]])
    }

    @Test("at the start nothing is behind, and at the end nothing is ahead")
    func theTwoEnds() {
        let line = Self.line([(0, 0), (60, 0), (100, 0)])
        let whole = [[.zero, CGPoint(x: 60, y: 0), CGPoint(x: 100, y: 0)]]

        let start = line.split(at: TrailWayBehind(position: 0, isTowardsStart: false), near: nil)
        #expect(start.behind.isEmpty)
        #expect(start.ahead == whole)

        let end = line.split(at: TrailWayBehind(position: 1, isTowardsStart: false), near: nil)
        #expect(end.behind == whole)
        #expect(end.ahead.isEmpty)
    }

    @Test("a line of no length is drawn whole, at the line's own width")
    func noLengthIsDrawnWhole() {
        let line = Self.line([(20, 20), (20, 20)])
        let split = line.split(at: TrailWayBehind(position: 0.5, isTowardsStart: false), near: CGPoint(x: 20, y: 20))
        #expect(split.behind == line.walked)
        #expect(split.ahead.isEmpty)
    }

    // MARK: The ends

    @Test("a line keeps its two ends, whatever kind of leg leaves or arrives at them")
    func lineKeepsItsEnds() {
        let line = Self.line([(0, 0), (50, 0), (50, 400)], pauses: [2])
        #expect(line.start == .zero)
        #expect(line.end == CGPoint(x: 50, y: 400))
        #expect(Self.line([]).start == nil)
    }
}

// swiftlint:enable no_magic_numbers
