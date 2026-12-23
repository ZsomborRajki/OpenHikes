//
//  TrailDraftTraceTests.swift
//  OpenHikesTests
//
//  A drawn line, put on the route: which of the route's ends it joins, and
//  what the route holds once it has.
//
//  The claims are the ones the request for the feature made: the line fills
//  the start and the destination, what it passes becomes stops between them,
//  and the legs are the ways that were drawn — there at once, with nothing
//  asked of the router, and written down with the stops so a restore draws
//  them again.
//
//  Every line is drawn as the app draws one: held on the route as the finger
//  lifts, then settled as what it came to.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@MainActor
@Suite("Trail draft trace")
struct TrailDraftTraceTests {
    private typealias Ground = TrailStrokeGround

    /// A spot on the line the ways run along: `step` thousandths of a degree
    /// north of its south end. Every coordinate here is read through this,
    /// so a way's end and the stop it arrives at are one value.
    private static func spot(_ step: Int) -> CLLocationCoordinate2D {
        Ground.onRidge(47.7000 + Double(step) * 0.001)
    }

    private static let south = spot(0)
    private static let middle = spot(5)
    private static let north = spot(10)

    /// A way due north between two spots, with every spot between them.
    private static func way(from first: Int, to last: Int) -> [RouteCoordinate] {
        (first...last).map { RouteCoordinate(spot($0)) }
    }

    /// The two ways ``drawHutLine(on:)`` puts on the route.
    private static let hutWays = [way(from: 0, to: 5), way(from: 5, to: 10)]

    /// Draws a line from south to north past a named hut half way: three
    /// stops, two ways.
    private static func drawHutLine(on draft: TrailDraft, with stroke: TrailStroke? = nil) {
        draw(
            stroke ?? Self.stroke([south, north]),
            on: draft,
            as: matched(way(from: 0, to: 10), passing: [(5, "Saddle Hut")])
        )
    }

    /// `line` as one stretch on a path, past a named place at each of these
    /// points of it.
    private static func matched(
        _ line: [RouteCoordinate],
        passing places: [(index: Int, name: String)] = []
    ) -> TrailTrace {
        let distances = TrailStrokeLine(line).distances
        return TrailTrace(
            pieces: [TrailTracePiece(coordinates: line, isMatched: true)],
            passed: places.map { index, name in
                TrailPlaceRow(
                    place: TrailPlace(coordinate: line[index].clCoordinate, name: name, symbol: .shelter),
                    anchor: TrailPlaceAnchor(distanceAlongRouteMeters: distances[index], offRouteMeters: 0)
                )
            }
        )
    }

    private static func draw(_ stroke: TrailStroke, on draft: TrailDraft, as trace: TrailTrace) {
        draft.hold(stroke)
        draft.settle(stroke, as: trace)
    }

    private static func stroke(_ spots: [CLLocationCoordinate2D], reach: Double = 40) -> TrailStroke {
        Ground.stroke(through: spots, reach: reach)
    }

    // MARK: Onto an empty route

    @Test("a line on an empty route fills the start, the destination and the stops between")
    func fillsAnEmptyRoute() {
        let draft = TrailDraft()

        Self.drawHutLine(on: draft)

        #expect(draft.waypoints.map(\.name) == ["", "Saddle Hut", ""])
        #expect(draft.waypoints.first?.routeCoordinate == RouteCoordinate(Self.south))
        #expect(draft.waypoints.last?.routeCoordinate == RouteCoordinate(Self.north))
        #expect(draft.canBeSaved)
        #expect(!draft.startIsOpen)
    }

    @Test("the legs are the ways that were drawn, with nothing left to ask")
    func legsAreTheDrawnWays() {
        let draft = TrailDraft()

        Self.drawHutLine(on: draft)

        #expect(draft.legs.map(\.snap) == [.snapped, .snapped])
        #expect(draft.legs.map(\.coordinates) == Self.hutWays)
        #expect(draft.legsAwaitingRoutes(retryingRefusals: true).isEmpty)
        let length = RouteGeometry.distanceMeters(from: Self.south, to: Self.north)
        #expect(draft.distanceMeters.isApproximatelyEqual(to: length, absoluteTolerance: 1))
    }

    @Test("the drawn ways are written down with the stops, and a restore draws them again")
    func drawnWaysSurviveARestore() throws {
        let draft = TrailDraft()
        Self.drawHutLine(on: draft)
        let chosen = draft.chosenLegs
        #expect(chosen.map(\.coordinates) == Self.hutWays)

        // A restore, and the router's own answer for the first leg: some
        // other way round, with the drawn one nowhere in it.
        let restored = TrailDraft()
        restored.replace(with: .drawing(waypoints: draft.waypoints, places: [], snapsToPaths: true, chosenLegs: chosen))
        let ends = try #require(restored.legs.first?.ends)
        restored.beginRouting([ends])
        let detour = [ends.start, RouteCoordinate(Ground.onRidge(47.7025, eastMeters: 400)), ends.end]
        restored.apply(
            TrailLegRoute(coordinates: detour, distanceMeters: detour.lengthMeters, snap: .snapped, alternatives: []),
            to: ends
        )

        #expect(restored.legs.first?.coordinates == Self.hutWays[0])
    }

    @Test("stops with no way between them are joined straight, and asked about")
    func looseStopsAreAskedAbout() {
        let draft = TrailDraft()
        let spots = [Self.south, Self.middle, Self.north]
        let loose = TrailTracePiece(coordinates: spots.map(RouteCoordinate.init), isMatched: false)

        Self.draw(Self.stroke(spots), on: draft, as: TrailTrace(pieces: [loose]))

        #expect(draft.waypoints.count == 3)
        #expect(draft.legs.map(\.snap) == [.freehand, .freehand])
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false).count == 2)
        #expect(draft.chosenLegs.isEmpty)
    }

    @Test("a line that came to nothing changes nothing")
    func nothingChangesNothing() {
        let draft = TrailDraft()
        draft.append(Self.south)

        // A finger that never left the spot it was put down on.
        Self.draw(Self.stroke([Self.north]), on: draft, as: TrailTrace(pieces: []))

        #expect(draft.waypoints.count == 1)
        #expect(draft.legs.isEmpty)
    }

    // MARK: Onto a route

    @Test("a line begun on the route's last point goes on from it")
    func continuesFromTheLastPoint() {
        let draft = TrailDraft()
        draft.append(Ground.onRidge(47.6950))
        draft.append(Self.south)
        let begun = Self.stroke([Ground.onRidge(47.7001, eastMeters: 12), Self.north])

        let ends = draft.traceEnds(for: begun)

        #expect(ends.start == RouteCoordinate(Self.south))
        #expect(ends.loopStart == nil)
        #expect(ends.pointsBefore == 2)

        // What the plan makes of a line joined there: no first stop, and a
        // way that begins on the route's last point.
        Self.draw(begun, on: draft, as: Self.matched(Self.way(from: 0, to: 10)))

        #expect(draft.waypoints.count == 3)
        #expect(draft.legs.last?.snap == .snapped)
        #expect(draft.legs.last?.coordinates.count == 11)
    }

    @Test("a line begun away from the route is added after it, and the gap is asked about")
    func addedAfterTheRoute() {
        let draft = TrailDraft()
        draft.append(Ground.onRidge(47.6900))
        draft.append(Ground.onRidge(47.6950))
        let away = Self.stroke([Self.south, Self.north])

        #expect(draft.traceEnds(for: away).start == nil)
        Self.drawHutLine(on: draft, with: away)

        #expect(draft.waypoints.count == 5)
        #expect(draft.legs.map(\.snap) == [.freehand, .freehand, .snapped, .snapped])
    }

    @Test("a way drawn from a point that has since moved is not run on from there, and the gap is asked about")
    func wayIsNotRunFromAMovedPoint() {
        let draft = TrailDraft()
        let moved = Ground.onRidge(47.6950)
        let way = Self.way(from: 0, to: 10)
        draft.append(Self.south)
        let stroke = Self.stroke([Self.south, Self.north])
        draft.hold(stroke)
        #expect(draft.waypoints.count == 2, "begun on the route's point")

        draft.move(waypointAt: 0, to: moved)
        draft.settle(stroke, as: Self.matched(way))

        #expect(draft.waypoints.map(\.routeCoordinate) == [moved, Self.south, Self.north].map(RouteCoordinate.init))
        #expect(draft.legs.map(\.snap) == [.freehand, .snapped])
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false).count == 1)
        #expect(draft.chosenLegs.map(\.coordinates) == [way])
    }

    // MARK: The one point

    @Test("a line from the route's one point makes it the start")
    func oneStartIsContinued() {
        let draft = TrailDraft()
        draft.append(Self.south)

        let ends = draft.traceEnds(for: Self.stroke([Ground.onRidge(47.7001, eastMeters: -15), Self.north]))

        #expect(ends.start == RouteCoordinate(Self.south))
        #expect(ends.destination == nil)
    }

    @Test("a line brought to the route's one point ends on that pin")
    func oneDestinationIsArrivedAt() throws {
        let draft = TrailDraft()
        draft.append(Self.north)
        let pin = try #require(draft.waypoints.first)
        let brought = Self.stroke([Self.south, Ground.onRidge(47.7099, eastMeters: 14)])

        let ends = draft.traceEnds(for: brought)
        #expect(ends.destination == RouteCoordinate(Self.north))
        #expect(ends.start == nil)

        Self.drawHutLine(on: draft, with: brought)

        #expect(draft.waypoints.count == 3)
        #expect(draft.waypoints.last?.id == pin.id, "the pin the line was brought to is the destination")
        #expect(draft.waypoints.first?.routeCoordinate == RouteCoordinate(Self.south))
        #expect(draft.legs.map(\.snap) == [.snapped, .snapped])
    }

    @Test("with only a destination, a line drawn elsewhere goes in before it")
    func goesBeforeAnOpenStart() throws {
        let draft = TrailDraft()
        draft.fill(.end, with: Ground.onRidge(47.7200))
        #expect(draft.startIsOpen)
        let destination = try #require(draft.waypoints.first)

        Self.drawHutLine(on: draft)

        #expect(!draft.startIsOpen)
        #expect(draft.waypoints.count == 4)
        #expect(draft.waypoints.last?.id == destination.id)
        #expect(draft.legs.map(\.snap) == [.snapped, .snapped, .freehand])
    }

    // MARK: Loops

    @Test("a long line drawn back to where it began on an empty map closes on itself")
    func emptyMapLoop() {
        let draft = TrailDraft()
        let round = Self.stroke([
            Self.south,
            Ground.onRidge(47.7050, eastMeters: 500),
            Self.north,
            Ground.onRidge(47.7001, eastMeters: 20),
        ])
        let slip = Self.stroke([Self.south, Ground.onRidge(47.7005), Ground.onRidge(47.7001, eastMeters: 10)])

        #expect(draft.traceEnds(for: round).closesOnItself)
        #expect(!draft.traceEnds(for: slip).closesOnItself, "too short to have gone anywhere")
    }

    @Test("a line brought round to the route's start closes the route with the way drawn")
    func closesTheRoute() {
        let draft = TrailDraft()
        for spot in [Self.south, Ground.onRidge(47.7050, eastMeters: 600), Self.north] { draft.append(spot) }
        let home = Self.stroke([Ground.onRidge(47.7099, eastMeters: 10), Ground.onRidge(47.7002, eastMeters: -12)])

        let ends = draft.traceEnds(for: home)
        #expect(ends.start == RouteCoordinate(Self.north))
        #expect(ends.loopStart == RouteCoordinate(Self.south))
        #expect(ends.closesLoop)

        let back = Array(Self.way(from: 0, to: 10).reversed())
        Self.draw(home, on: draft, as: Self.matched(back))

        #expect(draft.returnsToStart)
        #expect(draft.waypoints.count == 3)
        #expect(draft.returnLeg?.snap == .snapped)
        #expect(draft.returnLeg?.coordinates == back)
    }

    @Test("a route that is already a loop is met at its start only by its way back")
    func loopIsMetByItsWayBack() {
        let draft = TrailDraft()
        let east = Ground.onRidge(47.7050, eastMeters: 600)
        for spot in [Self.south, east, Self.north] { draft.append(spot) }
        draft.setReturnsToStart(true)

        #expect(draft.traceEnds(for: Self.stroke([Self.north, Self.south])).loopStart == RouteCoordinate(Self.south))
        #expect(draft.traceEnds(for: Self.stroke([east, Self.south])).loopStart == nil)
    }

    @Test("a loop of its own keeps its way back")
    func ownLoopKeepsItsWayBack() {
        let draft = TrailDraft()
        let east = RouteCoordinate(Ground.onRidge(47.7050, eastMeters: 600))
        let start = RouteCoordinate(Self.south)
        let far = RouteCoordinate(Self.north)

        let round = Self.stroke([start, east, far, start].map(\.clCoordinate))
        // Two huts, so the loop's stops stand where the line turns.
        Self.draw(round, on: draft, as: Self.matched(
            [start, east] + Self.way(from: 0, to: 10).reversed(),
            passing: [(1, "East Hut"), (2, "Far Hut")]
        ))

        #expect(draft.returnsToStart)
        #expect(draft.legs.count == 3)
        #expect(draft.legs.allSatisfy { $0.snap == .snapped })
        #expect(draft.chosenLegs.count == 3)
    }
}
