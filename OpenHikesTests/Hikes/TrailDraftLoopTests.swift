//
//  TrailDraftLoopTests.swift
//  OpenHikesTests
//
//  A route that goes back to where it began: ``TrailDraft/returnsToStart``.
//
//  The loop is a fact about the route, not one more point on top of the
//  first. What these hold is everything that follows from that: one leg more
//  and no point more, a loop that stays closed while it is added to, and a
//  start that is an end of two legs.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@MainActor
@Suite("Trail draft loop")
struct TrailDraftLoopTests {
    private enum Line {
        static let longitude: Double = -122.03
        static let south: Double = 37.3300
        static let middle: Double = 37.3320
        static let north: Double = 37.3340
        static let aside: Double = -122.02
    }

    private static func coordinate(_ latitude: Double, _ longitude: Double = Line.longitude) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Three points that are not on one line, so the way back is ground the
    /// way out did not cover.
    private static func triangle() -> TrailDraft {
        let draft = TrailDraft()
        draft.append(coordinate(Line.south))
        draft.append(coordinate(Line.middle, Line.aside))
        draft.append(coordinate(Line.north))
        return draft
    }

    @Test("two points make a way out, which cannot return")
    func twoPointsCannotReturn() {
        let draft = TrailDraft()
        draft.append(Self.coordinate(Line.south))
        draft.append(Self.coordinate(Line.north))
        #expect(!draft.offersReturnToStart)

        draft.setReturnsToStart(true)

        #expect(!draft.returnsToStart)
        #expect(draft.legs.count == 1)
    }

    @Test("closing adds one leg, from the last point to the first, and no point")
    func closingAddsTheWayBack() throws {
        let draft = Self.triangle()
        let open = draft.distanceMeters
        #expect(draft.offersReturnToStart)

        draft.setReturnsToStart(true)

        #expect(draft.returnsToStart)
        #expect(!draft.offersReturnToStart)
        #expect(draft.waypoints.count == 3)
        #expect(draft.legs.count == 3)
        let back = try #require(draft.returnLeg)
        #expect(back.ends == TrailLegEnds(from: draft.waypoints[2], to: draft.waypoints[0]))
        #expect(back.id == draft.waypoints[0].id, "it arrives at the first point, which no other leg does")
        #expect(draft.distanceMeters.isApproximatelyEqual(to: open + back.distanceMeters, absoluteTolerance: 0.001))
        // The route a save writes ends where it began.
        #expect(draft.routeCoordinates.first == draft.routeCoordinates.last)
        // And every stop still sits where it sat along the line.
        #expect(draft.distanceAlongLine(toWaypointAt: 2).isApproximatelyEqual(to: open, absoluteTolerance: 0.001))
    }

    @Test("opening the loop takes the way back away again")
    func openingRemovesTheWayBack() {
        let draft = Self.triangle()
        let open = draft.distanceMeters
        draft.setReturnsToStart(true)

        draft.setReturnsToStart(false)

        #expect(draft.legs.count == 2)
        #expect(draft.returnLeg == nil)
        #expect(draft.distanceMeters.isApproximatelyEqual(to: open, absoluteTolerance: 0.001))
        #expect(draft.role(ofWaypointAt: 2) == .end)
    }

    /// What makes it a property worth having: the loop stays closed while the
    /// hiker keeps drawing it.
    @Test("a stop added to a loop goes in before the way back")
    func aStopGoesInBeforeTheWayBack() throws {
        let draft = Self.triangle()
        draft.setReturnsToStart(true)
        let fourth = Self.coordinate(37.3360, Line.aside)

        draft.addStop(fourth, named: "Fourth")

        #expect(draft.returnsToStart)
        #expect(draft.waypoints.last?.name == "Fourth")
        #expect(draft.legs.count == 4)
        let back = try #require(draft.returnLeg)
        #expect(back.ends == TrailLegEnds(from: draft.waypoints[3], to: draft.waypoints[0]))
    }

    @Test("a stop pressed onto the way back becomes the last stop")
    func aStopOnTheWayBackIsLast() {
        let draft = Self.triangle()
        draft.setReturnsToStart(true)

        draft.addStop(Self.coordinate(Line.middle), named: "On the way back", preferringLeg: 2)

        #expect(draft.waypoints.map(\.name) == ["", "", "", "On the way back"])
        #expect(draft.returnsToStart)
    }

    @Test("a loop cut below three points is a way out again")
    func aShortLoopOpens() {
        let draft = Self.triangle()
        draft.setReturnsToStart(true)

        draft.remove(atOffsets: IndexSet(integer: 1))

        #expect(!draft.returnsToStart)
        #expect(draft.legs.count == 1)
        #expect(draft.role(ofWaypointAt: 1) == .end)
    }

    @Test("reordering a loop keeps it closed, back to whichever point is now first")
    func aReorderKeepsTheLoop() throws {
        let draft = Self.triangle()
        draft.setReturnsToStart(true)

        draft.moveWaypoints(fromOffsets: IndexSet(integer: 2), toOffset: 0)

        #expect(draft.returnsToStart)
        let back = try #require(draft.returnLeg)
        #expect(back.ends == TrailLegEnds(from: draft.waypoints[2], to: draft.waypoints[0]))
    }

    /// The start of a loop is where its last leg arrives, so dragging it has
    /// to bend that leg too — see ``TrailWaypointDrag/adjacentLegIndices``.
    @Test("the start of a loop is an end of its last leg as well as its first")
    func theStartBendsBothItsLegs() throws {
        let draft = Self.triangle()
        draft.setReturnsToStart(true)

        #expect(draft.beginDrag(ofWaypointAt: 0))
        let start = try #require(draft.drag)
        #expect(Set(start.adjacentLegIndices).isSuperset(of: [0, 2]))
        draft.cancelDrag()

        #expect(draft.beginDrag(ofWaypointAt: 1))
        let stop = try #require(draft.drag)
        #expect(stop.adjacentLegIndices == [0, 1])
        draft.cancelDrag()

        draft.setReturnsToStart(false)
        #expect(draft.beginDrag(ofWaypointAt: 0))
        #expect(draft.drag?.adjacentLegIndices == [-1, 0], "an open route's start has nothing arriving")
    }

    @Test("a restored loop comes back closed, and one too short to be a loop does not")
    func aRestoredLoopIsClosed() {
        let points = [Line.south, Line.middle, Line.north].map { TrailWaypoint(coordinate: Self.coordinate($0)) }
        let draft = TrailDraft()

        draft.replace(with: .drawing(waypoints: points, places: [], snapsToPaths: false, returnsToStart: true))
        #expect(draft.returnsToStart)
        #expect(draft.legs.count == 3)

        draft.replace(with: .drawing(
            waypoints: Array(points.prefix(2)),
            places: [],
            snapsToPaths: false,
            returnsToStart: true
        ))
        #expect(!draft.returnsToStart)
    }

    /// The way back is a leg like any other: closing costs one question of
    /// the router, about that leg and no other.
    @Test("closing a loop asks the router about the way back, and only that")
    func closingAsksOnce() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = TrailDraftController(router: router)
        maker.setEditing(true)
        maker.appendWaypoint(at: Self.coordinate(Line.south))
        maker.appendWaypoint(at: Self.coordinate(Line.middle, Line.aside))
        maker.appendWaypoint(at: Self.coordinate(Line.north))
        await settleDelegateHop(until: "the two legs to settle") {
            maker.draft.legs.count == 2 && maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let before = await router.askedCount()

        maker.setReturnsToStart(true)

        await settleDelegateHop(until: "the way back to settle") {
            maker.draft.legs.count == 3 && maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let asked = await router.askedEnds()
        #expect(asked.count == before + 1)
        #expect(asked.last == TrailLegEnds(from: maker.draft.waypoints[2], to: maker.draft.waypoints[0]))
    }

    @Test("a loop is closed and opened only while the maker is up")
    func theLoopNeedsTheMaker() {
        let maker = TrailDraftController()
        maker.setEditing(true)
        for latitude in [Line.south, Line.middle, Line.north] { maker.appendWaypoint(at: Self.coordinate(latitude)) }
        maker.setEditing(false)

        maker.setReturnsToStart(true)

        #expect(!maker.draft.returnsToStart)
    }
}
