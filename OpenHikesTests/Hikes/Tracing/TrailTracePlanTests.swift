//
//  TrailTracePlanTests.swift
//  OpenHikesTests
//
//  What a drawn line puts on the route: where it begins, where it ends, and
//  the named places it passes between — each with the way drawn to it.
//
//  The rule a hiker would notice broken is the last one. Asked afresh, the
//  router joins two stops by the shortest way, so a stop that did not carry
//  the way drawn to it would move the line off the path the finger followed.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail trace plan")
struct TrailTracePlanTests {
    private typealias Ground = TrailStrokeGround

    /// A line due north with a point every hundred metres.
    private static func line(meters: Double, from latitude: Double = 47.7000) -> [RouteCoordinate] {
        let steps = Int(meters / 100)
        return (0...steps).map { step in
            RouteCoordinate(Ground.onRidge(latitude + Double(step) * 100 / RouteGeometry.metersPerDegreeLatitude))
        }
    }

    private static func matched(_ coordinates: [RouteCoordinate]) -> TrailTracePiece {
        TrailTracePiece(coordinates: coordinates, isMatched: true)
    }

    /// A place `meters` along a line and `off` metres from it.
    private static func place(_ name: String, at meters: Double, off: Double = 5) -> TrailPlaceRow {
        TrailPlaceRow(
            place: TrailPlace(latitude: 0, longitude: 0, name: name, symbol: .shelter),
            anchor: TrailPlaceAnchor(distanceAlongRouteMeters: meters, offRouteMeters: off)
        )
    }

    /// A line that passes no place, on a route it neither begins from nor is
    /// brought to, unless the test says otherwise.
    private static func route(
        for pieces: [TrailTracePiece],
        passing passed: [TrailPlaceRow] = [],
        between ends: TrailTraceEnds = TrailTraceEnds()
    ) -> TrailTraceRoute {
        TrailTracePlan.route(for: pieces, passing: passed, between: ends)
    }

    /// The ways end to end, each joint once: the line the stops were cut
    /// from.
    private static func drawn(_ route: TrailTraceRoute) -> [RouteCoordinate] {
        (route.stops.map(\.way) + [route.wayBack]).filter { !$0.isEmpty }
            .flatMap(\.self)
            .removingRepeats()
    }

    // MARK: The two ends

    @Test("a line with nothing on it is its two ends and the way between them")
    func lineIsItsTwoEnds() {
        let line = Self.line(meters: 2000)

        let route = Self.route(for: [Self.matched(line)])

        #expect(route.stops.map(\.coordinate) == [line[0], line[20]])
        #expect(route.stops[0].way.isEmpty)
        #expect(route.stops[1].way == line)
        let isUnnamed = route.stops.allSatisfy(\.name.isEmpty)
        #expect(isUnnamed)
        #expect(!route.returnsToStart)
    }

    @Test("no pieces come to nothing")
    func nothingComesToNothing() {
        #expect(Self.route(for: []) == .nothing)
        #expect(Self.route(for: [Self.matched([Self.line(meters: 100)[0]])]) == .nothing)
    }

    // MARK: Places

    @Test("a named place on the line is a stop, where the line meets it")
    func namedPlaceIsAStop() {
        let line = Self.line(meters: 2000)

        let route = Self.route(for: [Self.matched(line)], passing: [Self.place("Saddle Hut", at: 850)])

        #expect(route.stops.map(\.name) == ["", "Saddle Hut", ""])
        let hut = route.stops[1]
        let way = hut.way
        #expect(way.first == line[0])
        #expect(way.last == hut.coordinate)
        #expect(way.lengthMeters.isApproximatelyEqual(to: 850, absoluteTolerance: 0.5))
        // And the way on from it begins on it, so the line is whole.
        #expect(route.stops[2].way.first == hut.coordinate)
        #expect(Self.drawn(route).lengthMeters.isApproximatelyEqual(to: line.lengthMeters, absoluteTolerance: 0.5))
    }

    @Test("a place is passed over when it has no name, is off the line, or is at an end")
    func passesOverWhatIsNoStop() {
        let line = Self.line(meters: 3000)
        let passed = [
            Self.place("", at: 1000),
            Self.place("Far Spring", at: 1500, off: 80),
            Self.place("Car Park", at: 60),
            Self.place("Summit Cross", at: 2950),
        ]

        let route = Self.route(for: [Self.matched(line)], passing: passed)

        #expect(route.stops.count == 2)
    }

    @Test("a place close behind another, or met again under its name, is not a second stop")
    func keepsPlacesApart() {
        let line = Self.line(meters: 4000)
        let passed = [
            Self.place("Mill", at: 1000),
            Self.place("Mill Spring", at: 1100),
            Self.place("Brook", at: 2000),
            Self.place("Brook", at: 3000),
        ]

        let route = Self.route(for: [Self.matched(line)], passing: passed)

        #expect(route.stops.map(\.name) == ["", "Mill", "Brook", ""])
    }

    @Test("a line through a village does not stop at every bench")
    func thinsPlacesOnALongLine() {
        let line = Self.line(meters: 30_000)
        let passed = (1..<100).map { Self.place("Bench \($0)", at: Double($0) * 300) }

        let route = Self.route(for: [Self.matched(line)], passing: passed)

        let named = route.stops.filter { !$0.name.isEmpty }
        #expect(named.count <= TrailTracePlan.maximumPlaceStops)
        #expect(named.count >= TrailTracePlan.maximumPlaceStops - 1)
    }

    // MARK: Long and loose stretches

    @Test("a long stretch is cut so that no way is too long to ask about again")
    func cutsLongWays() {
        let line = Self.line(meters: 20_000)

        let route = Self.route(for: [Self.matched(line)])

        let ways = route.stops.map(\.way).filter { !$0.isEmpty }
        #expect(ways.count == 3)
        #expect(ways.allSatisfy { $0.lengthMeters <= TrailTracePlan.maximumLegMeters })
        #expect(TrailTracePlan.maximumLegMeters < OverpassTrailLegRouter.maximumLegMeters)
        // The cuts add the points the ways meet at and move nothing.
        let drawn = Self.drawn(route)
        #expect(drawn.count == line.count + 2)
        #expect(line.allSatisfy { drawn.contains($0) })
        #expect(drawn.lengthMeters.isApproximatelyEqual(to: line.lengthMeters, absoluteTolerance: 0.5))
    }

    @Test("a stretch with no path under it is its points, with nothing chosen between them")
    func looseStretchIsItsPoints() {
        let points = Self.line(meters: 300)
        let loose = TrailTracePiece(coordinates: points, isMatched: false)

        let route = Self.route(for: [loose], passing: [Self.place("Hut", at: 150)])

        #expect(route.stops.map(\.coordinate) == points)
        #expect(route.stops.allSatisfy { $0.way.isEmpty && $0.name.isEmpty })
    }

    @Test("a line on and off the path keeps the way where there is one")
    func mixedPiecesShareTheirJoints() throws {
        let onPath = Self.line(meters: 1000)
        let joint = try #require(onPath.last)
        let off = [joint, RouteCoordinate(Ground.onRidge(47.7120, eastMeters: 700))]

        let route = Self.route(for: [
            Self.matched(onPath),
            TrailTracePiece(coordinates: off, isMatched: false),
        ])

        #expect(route.stops.map(\.coordinate) == [onPath[0], joint, off[1]])
        #expect(route.stops.map { !$0.way.isEmpty } == [false, true, false])
    }

    // MARK: Joining the route

    @Test("a line begun on the route's last point runs from it")
    func runsFromTheRoutesLastPoint() {
        let line = Self.line(meters: 1000)
        let last = RouteCoordinate(Ground.onRidge(47.6998, eastMeters: 6))
        let ends = TrailTraceEnds(pointsBefore: 2, start: last)

        let route = Self.route(for: [Self.matched(line)], between: ends)

        #expect(route.stops.count == 1)
        let way = route.stops[0].way
        #expect(way.first == last)
        #expect(way.last == line.last)
    }

    @Test("a line brought to the route's one point ends on it")
    func endsOnTheRoutesOnePoint() {
        let line = Self.line(meters: 1000)
        let destination = RouteCoordinate(Ground.onRidge(47.7091, eastMeters: -8))
        let ends = TrailTraceEnds(pointsBefore: 1, destination: destination)

        let route = Self.route(for: [Self.matched(line)], between: ends)

        #expect(route.stops.map(\.coordinate) == [line[0], destination])
        #expect(route.stops[1].way.last == destination)
    }

    @Test("a line drawn round to where it began is a loop of three points")
    func closesOnItself() {
        let line = Self.line(meters: 3000)
        let ends = TrailTraceEnds(closesOnItself: true)

        let route = Self.route(for: [Self.matched(line)], between: ends)

        #expect(route.returnsToStart)
        #expect(route.stops.count == TrailDraft.fewestPointsInALoop)
        let back = route.wayBack
        #expect(back.first == route.stops.last?.coordinate)
        #expect(back.last == route.stops.first?.coordinate)
        // Thirds of the way round, and the whole line still drawn.
        let second = route.stops[1].way
        #expect(second.lengthMeters.isApproximatelyEqual(to: line.lengthMeters / 3, absoluteTolerance: 1))
    }

    @Test("a loop keeps the place it passes and adds only the point it lacks")
    func loopKeepsItsPlace() {
        let line = Self.line(meters: 3000)

        let route = Self.route(
            for: [Self.matched(line)],
            passing: [Self.place("Lookout", at: 900)],
            between: TrailTraceEnds(closesOnItself: true)
        )

        #expect(route.returnsToStart)
        #expect(route.stops.map(\.name) == ["", "Lookout", ""])
    }

    @Test("a line brought round to the route's start closes the route")
    func closesTheRoute() {
        let line = Self.line(meters: 1000)
        let first = RouteCoordinate(Ground.onRidge(47.7092, eastMeters: 9))
        let last = RouteCoordinate(Ground.onRidge(47.6999, eastMeters: -4))
        let ends = TrailTraceEnds(pointsBefore: 3, start: last, loopStart: first)

        let route = Self.route(for: [Self.matched(line)], between: ends)

        #expect(route.returnsToStart)
        #expect(route.stops.isEmpty, "three points already: the line is the way back and nothing more")
        let back = route.wayBack
        #expect(back.first == last)
        #expect(back.last == first)
    }

    @Test("a line too short of points to be a loop ends beside the start")
    func tooFewPointsIsNoLoop() {
        // Loose, so nothing can be cut into it: two points.
        let points = [Self.line(meters: 100)[0], Self.line(meters: 100)[1]]
        let loose = TrailTracePiece(coordinates: points, isMatched: false)

        let route = Self.route(for: [loose], between: TrailTraceEnds(closesOnItself: true))

        #expect(!route.returnsToStart)
        #expect(route.stops.count == 2)
    }
}
