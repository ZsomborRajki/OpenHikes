//
//  TrailDraftHeldLineTests.swift
//  OpenHikesTests
//
//  A drawn line between the finger lifting and its paths being found: on the
//  route as it was drawn, and replaced by what it came to.
//
//  - **Held at once.** The line's two ends are stops and the finger's own
//    line is the leg between them, waiting, so the route can be saved the
//    moment the finger lifts.
//  - **Settled against the route as it is by then.** Nothing about where the
//    line meets the route is carried across the wait.
//  - **A line the hiker has changed is theirs**, and is not replaced.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail draft held line")
struct TrailDraftHeldLineTests {
    private typealias Ground = TrailStrokeGround

    private static let south = Ground.onRidge(47.7000)
    private static let middle = Ground.onRidge(47.7050)
    private static let north = Ground.onRidge(47.7100)
    private static let bend = Ground.onRidge(47.7025, eastMeters: 150)

    private static func stroke(_ spots: [CLLocationCoordinate2D]) -> TrailStroke {
        Ground.stroke(through: spots)
    }

    /// `stroke` as a tracer finds it over a path: one way, a little off the
    /// finger at both ends, as a line put onto a path is.
    private static func onPath(_ stroke: TrailStroke, shiftedEastMeters east: Double = 8) -> TrailTrace {
        let shifted = stroke.coordinates.map { spot in
            RouteCoordinate(Ground.onRidge(spot.latitude, eastMeters: east))
        }
        return TrailTrace(pieces: [TrailTracePiece(coordinates: shifted, isMatched: true)])
    }

    private static func coordinates(_ draft: TrailDraft) -> [RouteCoordinate] {
        draft.waypoints.map(\.routeCoordinate)
    }

    // MARK: Held

    @Test("a held line is two stops and the finger's line between them, waiting")
    func holdPutsTheLineOnTheRoute() {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.bend, Self.middle])

        draft.hold(stroke)

        #expect(Self.coordinates(draft) == [Self.south, Self.middle].map(RouteCoordinate.init))
        #expect(draft.canBeSaved)
        #expect(draft.legs.map(\.snap) == [.routing])
        #expect(draft.routeCoordinates == stroke.coordinates)
        #expect(draft.chosenLegs.isEmpty, "the finger's line is no way chosen")
        #expect(draft.legsAwaitingRoutes(retryingRefusals: true).isEmpty, "and the router is not asked about it")
        #expect(draft.heldLines.map(\.stroke) == [stroke])
    }

    @Test("a held line begun on the route's last point goes on from it")
    func holdJoinsTheRoute() {
        let draft = TrailDraft()
        draft.append(Self.south)
        draft.append(Self.middle)
        let stroke = Self.stroke([Ground.onRidge(47.7051, eastMeters: 10), Self.north])

        draft.hold(stroke)

        #expect(draft.waypoints.count == 3)
        #expect(draft.legs.last?.snap == .routing)
        #expect(draft.legs.last?.coordinates.first == RouteCoordinate(Self.middle))
    }

    // MARK: Settled

    @Test("what a line came to replaces it, and its end stops stay the stops they were")
    func settleReplacesTheLine() throws {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.bend, Self.middle])
        draft.hold(stroke)
        let held = draft.waypoints.map(\.id)
        let trace = Self.onPath(stroke)

        draft.settle(stroke, as: trace)

        #expect(draft.heldLines.isEmpty)
        #expect(draft.waypoints.map(\.id) == held, "the pins move; they are not replaced")
        let way = try #require(trace.pieces.first?.coordinates)
        #expect(Self.coordinates(draft) == [way.first, way.last])
        #expect(draft.legs.map(\.snap) == [.snapped])
        #expect(draft.routeCoordinates == way)
        #expect(draft.chosenLegs.map(\.coordinates) == [way])
    }

    @Test("a stop that did not move keeps what was looked up about it, and one that moved does not")
    func settleKeepsWhatAnUnmovedStopWasCalled() {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.middle])
        draft.hold(stroke)
        for point in draft.waypoints { draft.describe(waypointWith: point.id, as: "Ridge Path") }

        // Kept as drawn, the ends stand where they stood.
        draft.settle(stroke, as: .loose(stroke))
        #expect(draft.waypoints.map(\.name) == ["Ridge Path", "Ridge Path"])

        let second = Self.stroke([Ground.onRidge(47.7200), Ground.onRidge(47.7250)])
        draft.hold(second)
        for point in draft.waypoints.suffix(2) { draft.describe(waypointWith: point.id, as: "Far Path") }
        draft.settle(second, as: Self.onPath(second))
        #expect(draft.waypoints.suffix(2).map(\.name) == ["", ""])
    }

    @Test("a second line still held goes on from where the first settled")
    func laterLineFollowsTheSettledOne() throws {
        let draft = TrailDraft()
        let first = Self.stroke([Self.south, Self.middle])
        let second = Self.stroke([Self.middle, Self.north])
        draft.hold(first)
        draft.hold(second)
        #expect(draft.waypoints.count == 3)
        let firstTrace = Self.onPath(first)

        draft.settle(first, as: firstTrace)

        let settledEnd = try #require(firstTrace.pieces.first?.coordinates.last)
        #expect(draft.waypoints.count == 3)
        #expect(draft.legs.map(\.snap) == [.snapped, .routing])
        #expect(draft.legs.last?.coordinates.first == settledEnd, "drawn from the stop as it is now")
        #expect(draft.heldLines.map(\.stroke) == [second])

        draft.settle(second, as: Self.onPath(second))

        #expect(draft.legs.map(\.snap) == [.snapped, .snapped])
        #expect(draft.heldLines.isEmpty)
    }

    @Test("an answer for a line no longer held changes nothing, not even one drawn just like it")
    func answerForALineLetGoChangesNothing() throws {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.middle])
        draft.hold(stroke)
        let gone = try #require(draft.heldLines.first?.id)
        draft.clear()
        draft.hold(stroke)
        let own = try #require(draft.heldLines.first?.id)

        draft.receive(Self.onPath(stroke), forLine: gone)
        draft.settleFoundLines()
        #expect(draft.heldLines.map(\.id) == [own])
        #expect(draft.legs.map(\.snap) == [.routing])

        draft.receive(Self.onPath(stroke), forLine: own)
        draft.settleFoundLines()
        #expect(draft.heldLines.isEmpty)
        #expect(draft.legs.map(\.snap) == [.snapped])
    }

    @Test("a held line whose stop the hiker moved is theirs, and its leg is asked of the router")
    func changedLineIsNotReplaced() {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.bend, Self.middle])
        draft.hold(stroke)
        draft.move(waypointAt: 1, to: Self.north)
        let moved = draft.waypoints

        draft.settle(stroke, as: Self.onPath(stroke))

        #expect(draft.waypoints == moved)
        #expect(draft.heldLines.isEmpty)
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false).count == 1)
    }

    @Test("a held line built on by hand is not replaced, and what was held under it is let go")
    func lineBuiltOnIsNotReplaced() {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.middle])
        draft.hold(stroke)
        draft.append(Self.north)

        draft.settle(stroke, as: Self.onPath(stroke))

        #expect(Self.coordinates(draft) == [Self.south, Self.middle, Self.north].map(RouteCoordinate.init))
        let isWaiting = draft.legs.contains(where: \.snap.isRouting)
        #expect(!isWaiting, "no leg is left waiting for an answer that came and went")
    }

    // MARK: Given up

    @Test("held lines given up are kept as the stops they pass")
    func givenUpLinesKeepTheirShape() {
        let draft = TrailDraft()
        let stroke = Self.stroke([Self.south, Self.bend, Self.middle])
        draft.hold(stroke)

        draft.settleHeldLinesAsDrawn()

        #expect(draft.heldLines.isEmpty)
        #expect(draft.waypoints.count == 3, "the bend is a stop")
        let isWaiting = draft.legs.contains(where: \.snap.isRouting)
        #expect(!isWaiting)
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false).count == 2)
    }

    // MARK: Loops

    @Test("a held line that closed the route closes it again along the way it came to")
    func closedLoopSettlesAsOne() throws {
        let draft = TrailDraft()
        draft.append(Self.south)
        draft.append(Self.middle)
        draft.append(Self.north)
        let round = Self.stroke([Self.north, Ground.onRidge(47.7050, eastMeters: 150), Self.south])
        draft.hold(round)
        #expect(draft.returnsToStart)
        #expect(draft.waypoints.count == 3, "the way back is a leg, not a stop")
        #expect(draft.legs.last?.snap == .routing)

        draft.settle(round, as: Self.onPath(round))

        #expect(draft.returnsToStart)
        #expect(draft.waypoints.count == 3)
        let back = try #require(draft.legs.last)
        #expect(back.snap == .snapped)
        #expect(back.coordinates.first == RouteCoordinate(Self.north))
        #expect(back.coordinates.last == RouteCoordinate(Self.south))
    }

    @Test("a loop the hiker closed stays closed while a line on it settles")
    func ownLoopOutlivesASettle() {
        let draft = TrailDraft()
        draft.append(Self.south)
        let stroke = Self.stroke([Self.middle, Self.north])
        draft.hold(stroke)
        draft.setReturnsToStart(true)
        #expect(draft.returnsToStart)

        draft.settle(stroke, as: Self.onPath(stroke))

        #expect(draft.waypoints.count == 3)
        #expect(draft.returnsToStart)
    }
}
