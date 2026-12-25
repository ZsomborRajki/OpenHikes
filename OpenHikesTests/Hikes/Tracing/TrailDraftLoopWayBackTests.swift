//
//  TrailDraftLoopWayBackTests.swift
//  OpenHikesTests
//
//  A way back drawn with a finger on a route that is already a loop.
//
//  - **It is the loop's way back**, held and settled, and adds no stop.
//    Every other line drawn on a loop adds its own.
//  - **It stands over the way back the loop had**, which is there again if
//    the line is taken up, along the way chosen for it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail draft loop way back")
struct TrailDraftLoopWayBackTests {
    private typealias Ground = TrailStrokeGround

    private static let south = Ground.onRidge(47.7000)
    private static let middle = Ground.onRidge(47.7050)
    private static let north = Ground.onRidge(47.7100)
    private static let detour = Ground.onRidge(47.7050, eastMeters: 300)

    private static func stroke(_ spots: [CLLocationCoordinate2D]) -> TrailStroke {
        Ground.stroke(through: spots)
    }

    /// `stroke` as a tracer finds it over a path a little off the finger.
    private static func onPath(_ stroke: TrailStroke) -> TrailTrace {
        let shifted = stroke.coordinates.map { RouteCoordinate(Ground.onRidge($0.latitude, eastMeters: 8)) }
        return TrailTrace(pieces: [TrailTracePiece(coordinates: shifted, isMatched: true)])
    }

    private static func coordinates(_ draft: TrailDraft) -> [RouteCoordinate] {
        draft.waypoints.map(\.routeCoordinate)
    }

    /// South, middle, north and back to the south, closed by the hiker, with
    /// the way home round by ``detour`` picked over the router's own.
    private static func loop() throws -> TrailDraft {
        let draft = TrailDraft()
        for spot in [south, middle, north] { draft.append(spot) }
        draft.setReturnsToStart(true)
        let home = try #require(draft.returnLeg?.ends)
        let round = [home.start, RouteCoordinate(detour), home.end]
        draft.beginRouting(draft.legs.map(\.ends))
        for ends in draft.legs.map(\.ends) {
            let other = TrailLegPath(coordinates: round, distanceMeters: round.lengthMeters)
            draft.apply(
                TrailLegRoute(
                    coordinates: ends.straightCoordinates,
                    distanceMeters: ends.straightDistanceMeters,
                    snap: .snapped,
                    alternatives: ends == home ? [other] : []
                ),
                to: ends
            )
        }
        draft.chooseAlternative(0, forLegAt: 2)
        try #require(draft.returnLeg?.coordinates == round)
        return draft
    }

    /// From the last stop round to 12 m short of the start.
    private static var wayBack: TrailStroke {
        stroke([north, Ground.onRidge(47.7050, eastMeters: 150), Ground.onRidge(47.7000, eastMeters: 12)])
    }

    @Test("a way back drawn on a loop takes the place of its own, held and settled, with no stop added")
    func wayBackOfALoopIsItsOwn() throws {
        let draft = try Self.loop()
        let stops = draft.waypoints
        let drawn = Self.wayBack

        draft.hold(drawn)

        #expect(draft.waypoints == stops)
        #expect(draft.returnsToStart)
        #expect(draft.legs.map(\.snap) == [.snapped, .snapped, .routing])
        #expect(draft.returnLeg?.coordinates == drawn.coordinates + [RouteCoordinate(Self.south)])

        let trace = Self.onPath(drawn)
        draft.settle(drawn, as: trace)

        let way = try #require(trace.pieces.first?.coordinates)
        let settled = [RouteCoordinate(Self.north)] + way + [RouteCoordinate(Self.south)]
        #expect(draft.waypoints == stops)
        #expect(draft.returnsToStart)
        #expect(draft.heldLines.isEmpty)
        #expect(draft.legs.map(\.snap) == [.snapped, .snapped, .snapped])
        #expect(draft.returnLeg?.coordinates == settled)
        #expect(draft.chosenLegs.map(\.coordinates) == [settled])
    }

    @Test("a way back taken up again leaves the loop as it was, the way chosen home included")
    func liftedWayBackGivesTheLoopBack() throws {
        let draft = try Self.loop()
        let (stops, legs, chosen) = (draft.waypoints, draft.legs, draft.chosenLegs)
        draft.hold(Self.wayBack)
        #expect(draft.chosenLegs == chosen, "what is written down while it waits is the loop as it was")
        let line = try #require(draft.heldLines.first)

        #expect(draft.removeTraced(line) != nil)

        #expect(draft.waypoints == stops)
        #expect(draft.returnsToStart)
        #expect(draft.legs.dropLast() == legs.dropLast())
        #expect(draft.legs.map(\.coordinates) == legs.map(\.coordinates))
        #expect(draft.chosenLegs == chosen)
        let home = try #require(draft.returnLeg?.ends)
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false) == [home], "for the other ways to offer beside it")
    }

    @Test("only a line from the last stop to the start is a loop's way back")
    func otherLinesOnALoopAddTheirStops() throws {
        let nearStart = Ground.onRidge(47.7000, eastMeters: 12)
        let away = Ground.onRidge(47.6950)
        let lines: [(spots: [CLLocationCoordinate2D], added: [CLLocationCoordinate2D])] = [
            // Out from the start to the last stop.
            ([Self.south, Self.detour, Self.north], [Self.south, Self.north]),
            // From another stop to the start.
            ([Self.middle, nearStart], [Self.middle, nearStart]),
            // From the last stop, past the start.
            ([Self.north, nearStart, away], [away]),
        ]
        for line in lines {
            let draft = try Self.loop()
            let stops = draft.waypoints.map(\.routeCoordinate)
            let stroke = Self.stroke(line.spots)

            draft.hold(stroke)
            #expect(Self.coordinates(draft) == stops + line.added.map(RouteCoordinate.init))
            #expect(draft.returnsToStart)

            draft.settle(stroke, as: .asDrawn(stroke))
            #expect(Self.coordinates(draft) == stops + line.added.map(RouteCoordinate.init))
            #expect(draft.returnsToStart)
        }
    }

    @Test("a route of two stops has no way back of its own, and one drawn makes it a loop")
    func twoStopsAreClosedByTheLine() {
        let draft = TrailDraft()
        draft.append(Self.south)
        draft.append(Self.north)
        draft.setReturnsToStart(true)
        #expect(!draft.returnsToStart)

        draft.hold(Self.wayBack)

        #expect(draft.returnsToStart)
        #expect(draft.waypoints.count == 3, "a point on the way round, which a loop needs")
    }

    @Test("a way back drawn while the line before it waits is still the way back once both have settled")
    func wayBackFollowsAHeldLine() {
        // One point under the first line, so the loop is too short to be one
        // for the moment that line is off the route.
        let draft = TrailDraft()
        draft.append(Self.south)
        let first = Self.stroke([Self.detour, Self.north])
        draft.hold(first)
        draft.setReturnsToStart(true)
        let drawn = Self.wayBack
        draft.hold(drawn)
        #expect(draft.waypoints.count == 3)

        draft.settle(first, as: Self.onPath(first))

        #expect(draft.waypoints.count == 3)
        #expect(draft.returnLeg?.snap == .routing)
        let isTheHikers = draft.heldLines.allSatisfy { !$0.closedLoop }
        #expect(isTheHikers, "the loop was closed by hand, not by the line")

        draft.settle(drawn, as: Self.onPath(drawn))

        #expect(draft.waypoints.count == 3)
        #expect(draft.returnLeg?.snap == .snapped)
        #expect(draft.returnLeg?.coordinates.first == draft.waypoints.last?.routeCoordinate)
        #expect(draft.returnLeg?.coordinates.last == RouteCoordinate(Self.south))
    }

    @Test("a second way back drawn while the first waits is the one kept")
    func laterWayBackWins() throws {
        let draft = try Self.loop()
        let first = Self.wayBack
        let second = Self.stroke([Self.north, Self.detour, Self.south])
        draft.hold(first)
        draft.hold(second)

        draft.settle(first, as: .asDrawn(first))
        #expect(draft.returnLeg?.snap == .routing)
        #expect(draft.returnLeg?.coordinates == second.coordinates)
        draft.settle(second, as: .asDrawn(second))

        #expect(draft.waypoints.count == 3)
        #expect(draft.returnLeg?.snap == .snapped)
        #expect(draft.returnLeg?.coordinates == second.coordinates)
    }

    @Test("a router's answer asked for before the way back was drawn is not drawn over it")
    func lateAnswerLeavesTheDrawnWayBack() throws {
        let draft = TrailDraft()
        for spot in [Self.south, Self.middle, Self.north] { draft.append(spot) }
        draft.setReturnsToStart(true)
        let home = try #require(draft.returnLeg?.ends)
        draft.beginRouting([home])
        let drawn = Self.stroke([Self.north, Self.detour, Self.south])
        draft.hold(drawn)

        draft.apply(.straight(along: home, .snapped), to: home)
        draft.abandonRouting(of: home)

        #expect(draft.returnLeg?.snap == .routing)
        #expect(draft.returnLeg?.coordinates == drawn.coordinates)

        // Under a new mode the leg is the router's again.
        draft.setTravelMode(.driving)
        draft.beginRouting([home])
        draft.apply(.straight(along: home, .snapped), to: home)
        #expect(draft.returnLeg?.snap == .snapped)
    }

    @Test("a way back is let go once the hiker opens the loop or takes it on from another stop")
    func changedLoopLetsItsWayBackGo() throws {
        let changes: [(TrailDraft) -> Void] = [
            { $0.setReturnsToStart(false) },
            { $0.append(Self.detour) },
        ]
        for change in changes {
            let draft = try Self.loop()
            let drawn = Self.wayBack
            draft.hold(drawn)
            change(draft)
            let (stops, returns) = (draft.waypoints, draft.returnsToStart)

            draft.settle(drawn, as: Self.onPath(drawn))

            #expect(draft.waypoints == stops)
            #expect(draft.returnsToStart == returns)
            #expect(draft.heldLines.isEmpty)
            #expect(!draft.isRouting)
        }
    }

    @Test("a way back whose start has moved away is let go, and the loop stays closed over the same stops")
    func movedStartKeepsTheLoop() throws {
        let draft = try Self.loop()
        let drawn = Self.wayBack
        draft.hold(drawn)
        draft.move(waypointAt: 0, to: Ground.onRidge(47.6900))
        let stops = draft.waypoints

        draft.settle(drawn, as: .asDrawn(drawn))

        #expect(stops.count == 3)
        #expect(draft.waypoints == stops)
        #expect(draft.returnsToStart, "the hiker closed it")
        let home = try #require(draft.returnLeg?.ends)
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false).contains(home))
    }

    @Test("a way back given up is kept as the stops it passes, before the way back")
    func givenUpWayBackKeepsItsShape() throws {
        let draft = try Self.loop()
        draft.hold(Self.wayBack)

        // As the maker closes: its questions first, then its held lines.
        draft.stopRouting()
        draft.settleHeldLinesAsDrawn()

        #expect(draft.waypoints.count == 4, "the bend is a stop, and nothing is one beside the start")
        #expect(draft.returnsToStart)
        #expect(!draft.isRouting)
        let straight = draft.legs.suffix(2).map(\.ends.straightCoordinates)
        #expect(draft.legs.suffix(2).map(\.coordinates) == straight)
    }

    // MARK: In the maker

    private static let wayHome = stroke([north, Ground.onRidge(47.7050, eastMeters: 150), south])

    /// South, middle, north and back to the south, by *Back to Start*.
    private static func closeALoop(on maker: TrailDraftController) {
        for spot in [south, middle, north] { maker.appendWaypoint(at: spot, named: "Stop") }
        maker.setReturnsToStart(true)
    }

    private static func maker(
        _ tracer: StubTrailStrokeTracer,
        _ router: StubTrailLegRouter,
        store: TrailDraftStore? = nil
    ) -> TrailDraftController {
        let maker = TrailDraftController(store: store, router: router, tracing: TrailDraftTracing(tracer: tracer))
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        return maker
    }

    @Test("the router is not asked about a way back a finger has drawn since")
    func drawnWayBackIsNotAskedAbout() async throws {
        let tracer = StubTrailStrokeTracer(holding: true)
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = Self.maker(tracer, router)
        Self.closeALoop(on: maker)
        let home = try #require(maker.draft.returnLeg?.ends)
        await router.waitUntilAsked()

        // Drawn with the question about the way back still in the queue.
        maker.trace(Self.wayHome)
        await router.release()
        await settleDelegateHop(until: "the other legs to be answered") {
            maker.draft.legs.prefix(2).allSatisfy { $0.snap == .snapped }
        }
        #expect(maker.draft.returnLeg?.coordinates == Self.wayHome.coordinates)
        tracer.release()
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }

        #expect(maker.draft.waypoints.count == 3)
        #expect(maker.draft.returnLeg?.coordinates == Self.wayHome.coordinates)
        #expect(await !router.askedEnds().contains(home))
    }

    @Test("a loop reopened from what was saved while its way back waited is the loop, and then the way drawn")
    func wayBackSurvivesARestore() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let tracer = StubTrailStrokeTracer(holding: true)
        defer { tracer.release() }
        let maker = Self.maker(tracer, StubTrailLegRouter(answering: .snapped), store: store)
        Self.closeALoop(on: maker)

        maker.trace(Self.wayHome)
        #expect(store.load()?.waypoints.count == 3)
        #expect(store.load()?.returnsToStart == true)

        tracer.release()
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }
        let reopened = TrailDraftController(store: store)
        reopened.setEditing(true)

        #expect(reopened.draft.waypoints.count == 3)
        #expect(reopened.draft.returnsToStart)
        #expect(reopened.draft.returnLeg?.coordinates == Self.wayHome.coordinates)
    }

    @Test("a way back that waits while the route becomes a drive is kept as the stops it passes")
    func wayBackAcrossAModeChange() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        defer { tracer.release() }
        let maker = TrailDraftController(
            router: StubTrailLegRouter(answering: .snapped),
            travelRouters: [.driving: StubTrailLegRouter(answering: .snapped)],
            tracing: TrailDraftTracing(tracer: tracer)
        )
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        Self.closeALoop(on: maker)
        maker.trace(Self.wayHome)
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }

        maker.setTravelMode(.driving)
        await settleDelegateHop(until: "the drive's own way back") { maker.draft.returnLeg?.snap == .snapped }
        tracer.release()
        await settleDelegateHop(until: "the line and its legs to settle") {
            maker.draft.heldLines.isEmpty && !maker.draft.isRouting
        }

        #expect(maker.draft.waypoints.count == 4, "the bend, and no stop beside the start")
        #expect(maker.draft.returnsToStart)
        #expect(maker.draft.chosenLegs.isEmpty)
    }
}
