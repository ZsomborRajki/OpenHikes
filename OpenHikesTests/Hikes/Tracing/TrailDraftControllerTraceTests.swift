//
//  TrailDraftControllerTraceTests.swift
//  OpenHikesTests
//
//  A stroke handed to the maker, as far as the route it leaves: on the route
//  as it was drawn from the moment it is handed over, read under the maker's
//  own switches, replaced by what it was found to be, written down, and kept
//  by a maker that closed before its paths were found.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail draft controller trace")
struct TrailDraftControllerTraceTests {
    private typealias Ground = TrailStrokeGround

    private static let south = Ground.onRidge(47.7000)
    private static let middle = Ground.onRidge(47.7050)
    private static let north = Ground.onRidge(47.7100)

    private static func stroke(_ spots: [CLLocationCoordinate2D]) -> TrailStroke {
        Ground.stroke(through: spots)
    }

    /// A maker open with drawing on, over a leg router that answers
    /// `.snapped` and the tracer given.
    private static func maker(
        tracer: StubTrailStrokeTracer,
        router: StubTrailLegRouter? = StubTrailLegRouter(answering: .snapped),
        store: TrailDraftStore? = nil
    ) -> TrailDraftController {
        let maker = TrailDraftController(store: store, router: router, tracing: TrailDraftTracing(tracer: tracer))
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        return maker
    }

    @Test("a stroke on an empty route fills the start and the destination with the way between")
    func strokeFillsTheRoute() async {
        let tracer = StubTrailStrokeTracer()
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = Self.maker(tracer: tracer, router: router)
        let stroke = Self.stroke([Self.south, Self.north])

        maker.trace(stroke)
        #expect(maker.draft.heldLines.map(\.stroke) == [stroke])
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }

        #expect(maker.draft.waypoints.count == 2)
        #expect(maker.draft.canBeSaved)
        #expect(maker.draft.legs.map(\.snap) == [.snapped])
        #expect(maker.draft.legs.first?.coordinates == stroke.coordinates)
        #expect(tracer.asked.map(\.followingPaths) == [true])
        // Nothing left for the router: the way is the one drawn.
        await TrailDraftRoutingTests.routeAFollowingLeg(to: Ground.onRidge(47.7150), on: maker)
        #expect(await router.askedCount() == 1, "only the leg added by hand was asked about")
    }

    @Test("a second stroke begun where the first ended goes on from it")
    func secondStrokeContinues() async {
        let maker = Self.maker(tracer: StubTrailStrokeTracer())

        maker.trace(Self.stroke([Self.south, Self.middle]))
        maker.trace(Self.stroke([Ground.onRidge(47.7051, eastMeters: 10), Self.north]))
        await settleDelegateHop(until: "both lines to reach their paths") { maker.draft.heldLines.isEmpty }

        let stops = [Self.south, Self.middle, Self.north].map(RouteCoordinate.init)
        #expect(maker.draft.waypoints.map(\.routeCoordinate) == stops)
        #expect(maker.draft.legs.map(\.snap) == [.snapped, .snapped])
    }

    @Test("with Follow Paths off a stroke is asked to keep to the finger")
    func followPathsOffKeepsTheFinger() async {
        let tracer = StubTrailStrokeTracer()
        let maker = Self.maker(tracer: tracer)
        maker.setSnapsToPaths(false)

        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the drawn line to settle") { maker.draft.heldLines.isEmpty }

        #expect(tracer.asked.map(\.followingPaths) == [false])
        #expect(maker.draft.waypoints.count == 2)
        #expect(maker.draft.legs.map(\.snap) == [.freehand])
    }

    @Test("with no router for the mode a stroke is asked to keep to the finger")
    func noRouterKeepsTheFinger() async {
        let tracer = StubTrailStrokeTracer()
        let maker = Self.maker(tracer: tracer, router: nil)

        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the drawn line to settle") { maker.draft.heldLines.isEmpty }

        #expect(tracer.asked.map(\.followingPaths) == [false])
        #expect(maker.draft.waypoints.count == 2)
    }

    @Test("the drawn way is written down with the stops")
    func drawnWayIsPersisted() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = Self.maker(tracer: StubTrailStrokeTracer(), store: store)
        let stroke = Self.stroke([Self.south, Self.north])

        maker.trace(stroke)
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }

        let stored = try #require(store.load())
        #expect(stored.waypoints.count == 2)
        #expect(stored.chosenLegs.map(\.coordinates) == [stroke.coordinates])
    }

    @Test("a maker that closed before a line's paths were found keeps it as the stops it passes")
    func closedMakerKeepsTheLineAsStops() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer, store: store)
        maker.trace(Self.stroke([Self.south, Ground.onRidge(47.7050, eastMeters: 150), Self.north]))
        await settleDelegateHop(until: "the stroke to be asked about") { tracer.askedCount == 1 }

        maker.setEditing(false)

        #expect(!maker.tracing.isOn, "the next opening pans")
        #expect(maker.draft.heldLines.isEmpty)
        // The bend is a stop, so the shape outlives the line.
        #expect(maker.draft.waypoints.count == 3)
        #expect(store.load()?.waypoints.count == 3)
        let isWaiting = maker.draft.legs.contains(where: \.snap.isRouting)
        #expect(!isWaiting, "nothing is left waiting for an answer that will not be taken")

        // The effect that must follow the abandoned answer: a line drawn
        // after it is read and lands, and the route has only what the two
        // lines put there.
        tracer.release()
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        maker.trace(Self.stroke([Self.north, Ground.onRidge(47.7150)]))
        await settleDelegateHop(until: "the later line to reach its paths") { maker.draft.heldLines.isEmpty }

        #expect(maker.draft.waypoints.count == 4)
    }

    @Test("a discarded drawing takes nothing from a stroke still being read")
    func discardedDrawingTakesNothing() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the stroke to be asked about") { tracer.askedCount == 1 }

        maker.discard()
        #expect(maker.draft.isEmpty)
        #expect(maker.draft.heldLines.isEmpty)
        maker.trace(Self.stroke([Self.middle, Self.north]))
        await settleDelegateHop(until: "the later line to be asked about, with the first still out") {
            tracer.askedCount == 2
        }
        tracer.release()
        await settleDelegateHop(until: "the later line to reach its paths") { maker.draft.heldLines.isEmpty }

        #expect(maker.draft.waypoints.map(\.routeCoordinate) == [Self.middle, Self.north].map(RouteCoordinate.init))
    }

    // MARK: While a line's paths are being found

    @Test("a line is on the route as it was drawn from the moment it is handed over")
    func lineIsHeldAtOnce() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let tracer = StubTrailStrokeTracer(holding: true)
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = Self.maker(tracer: tracer, router: router, store: store)
        let stroke = Self.stroke([Self.south, Ground.onRidge(47.7050, eastMeters: 80), Self.north])

        maker.trace(stroke)

        #expect(maker.draft.waypoints.map(\.routeCoordinate) == [Self.south, Self.north].map(RouteCoordinate.init))
        #expect(maker.draft.canBeSaved)
        #expect(maker.draft.legs.map(\.snap) == [.routing])
        #expect(maker.draft.legs.first?.coordinates == stroke.coordinates)
        // Written down as its stops, with no way chosen: the line is the
        // finger's until its paths are found.
        #expect(store.load()?.waypoints.count == 2)
        #expect(store.load()?.chosenLegs.isEmpty == true)
        // And the router is not asked about a leg the tracer is reading.
        await settleDelegateHop(until: "the stroke to be asked about") { tracer.askedCount == 1 }
        #expect(await router.askedCount() == 0)
        tracer.release()
    }

    /// The line's leg is drawn as waiting too, and the reader is at work on the
    /// one before it.
    @Test("a reader passes over a line whose paths are still being found")
    func readerPassesOverAHeldLine() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = Self.maker(tracer: tracer, router: router)
        maker.appendWaypoint(at: Self.south)
        maker.appendWaypoint(at: Self.middle)

        maker.trace(Self.stroke([Self.middle, Self.north]))
        await settleDelegateHop(until: "the reader to be done") { maker.routingReader == nil }

        #expect(maker.draft.legs.map(\.snap) == [.snapped, .routing])
        #expect(await router.askedEnds() == maker.draft.legs.prefix(1).map(\.ends))
        tracer.release()
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }
        #expect(maker.draft.legs.map(\.snap) == [.snapped, .snapped])
    }

    @Test("a route saved while a line's paths are being found has the line")
    func saveKeepsALineStillBeingRead() async throws {
        let tracer = StubTrailStrokeTracer(holding: true)
        defer { tracer.release() }
        let context = try Fixture.modelContext()
        let maker = Self.maker(tracer: tracer)
        maker.appendWaypoint(at: Self.south, named: "Start")
        maker.appendWaypoint(at: Self.middle, named: "Saddle")
        let stroke = Self.stroke([Self.middle, Ground.onRidge(47.7075, eastMeters: 80), Self.north])
        maker.trace(stroke)
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }

        let hike = try #require(TrailDraftSave.hike(from: maker.draft, named: "Ridge", into: context))
        maker.discard()

        #expect(maker.draft.heldLines.isEmpty)
        #expect(hike.route.last == RouteCoordinate(Self.north))
        let bend = try #require(stroke.coordinates.dropFirst().first)
        #expect(hike.route.contains(bend), "along the finger's line, not straight to its end")
    }

    @Test("a line read while the route became a drive is read again, and no hiking way is kept")
    func modeChangedWhileReading() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        defer { tracer.release() }
        let maker = TrailDraftController(
            router: StubTrailLegRouter(answering: .snapped),
            travelRouters: [.driving: StubTrailLegRouter(answering: .snapped)],
            tracing: TrailDraftTracing(tracer: tracer)
        )
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        let stroke = Self.stroke([Self.south, Ground.onRidge(47.7050, eastMeters: 80), Self.north])
        maker.trace(stroke)
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }

        maker.setTravelMode(.driving)
        #expect(maker.draft.legs.first?.coordinates != stroke.coordinates, "a new mode owns its shapes")
        tracer.release()
        await settleDelegateHop(until: "the line and its legs to settle") {
            maker.draft.heldLines.isEmpty && !maker.draft.isRouting
        }

        #expect(tracer.asked.map(\.followingPaths) == [true, false])
        #expect(maker.draft.travelMode == .driving)
        #expect(maker.draft.chosenLegs.isEmpty)
        let keepsTheFootpath = maker.draft.legs.contains { $0.coordinates == stroke.coordinates }
        #expect(!keepsTheFootpath)
        // Kept as the stops it passes, the bend among them.
        #expect(maker.draft.waypoints.count == 3)
    }

    @Test("a line whose loop begins at another stop by the time its paths are found adds none")
    func routeChangedWhileReading() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        defer { tracer.release() }
        let maker = Self.maker(tracer: tracer)
        maker.appendWaypoint(at: Self.south, named: "Start")
        maker.appendWaypoint(at: Self.middle, named: "Saddle")
        maker.appendWaypoint(at: Self.north, named: "Summit")
        // Drawn from the summit round to the start, which closes the loop.
        let round = Self.stroke([Self.north, Ground.onRidge(47.7050, eastMeters: 150), Self.south])
        maker.trace(round)
        #expect(maker.draft.returnsToStart)
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }

        // The saddle becomes the start while the line is read.
        maker.arrangeRows(maker.draft.rows(1, 0, 2))
        tracer.release()
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }

        let stops = [Self.middle, Self.south, Self.north].map(RouteCoordinate.init)
        #expect(maker.draft.waypoints.map(\.routeCoordinate) == stops)
        #expect(maker.draft.returnsToStart, "back to the saddle, as the hiker arranged it")
    }

    @Test("a line's answer that lands while a stop is under a finger waits for the finger")
    func settlesAfterADrag() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.appendWaypoint(at: Ground.onRidge(47.6900), named: "Start")
        let stroke = Self.stroke([Self.south, Self.north])
        maker.trace(stroke)
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }
        #expect(maker.beginDrag(ofWaypointAt: 0))

        tracer.release()
        await settleDelegateHop(until: "the line to be read") { maker.draft.heldLines.first?.found != nil }
        #expect(maker.draft.legs.last?.snap == .routing, "still as it was drawn")

        maker.cancelDrag()

        #expect(maker.draft.legs.last?.snap == .snapped)
        #expect(maker.draft.heldLines.isEmpty)
    }

    // MARK: A drawn way, later

    @Test("a drawn way reopened where the router has no answer is still the way drawn")
    func reopenedWithoutAnAnswerKeepsTheDrawnWay() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = Self.maker(tracer: StubTrailStrokeTracer(), store: store)
        let stroke = Self.stroke([Self.south, Ground.onRidge(47.7050, eastMeters: 80), Self.north])
        maker.trace(stroke)
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }
        try #require(store.load()?.chosenLegs.map(\.coordinates) == [stroke.coordinates])
        maker.setEditing(false)

        let noAnswer = StubTrailLegRouter(answering: .unmapped(.noPathBetween))
        let reopened = TrailDraftController(store: store, router: noAnswer)
        reopened.setEditing(true)
        #expect(reopened.draft.routeCoordinates == stroke.coordinates, "on its way before any answer")
        await settleDelegateHop(until: "the reopened leg to be answered") {
            reopened.draft.legs.map(\.snap) == [.unmapped(.noPathBetween)]
        }

        #expect(reopened.draft.routeCoordinates == stroke.coordinates)
        #expect(reopened.draft.chosenLegs.map(\.coordinates) == [stroke.coordinates])
    }

    @Test("a path run on to a pin far from it is not said to be on paths all the way")
    func farPinIsNotSnapped() async throws {
        let tracer = TrailStrokeTracer(graph: StubTrailGraphProvider(graph: Ground.graph()), places: nil)
        let maker = TrailDraftController(
            router: StubTrailLegRouter(answering: .snapped),
            tracing: TrailDraftTracing(tracer: tracer)
        )
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        let pathStart = try #require(Ground.ridgeLatitudes.first)
        let pathEnd = try #require(Ground.ridgeLatitudes.last)
        let pin = Ground.onRidge(pathStart, eastMeters: 260)
        maker.appendWaypoint(at: pin, named: "Car Park")
        // Drawn zoomed far out, where a finger reaches the pin from the path.
        let stroke = Ground.stroke(through: [Ground.onRidge(pathStart), Ground.onRidge(pathEnd)], reach: 300)

        maker.trace(stroke)
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }

        let leg = try #require(maker.draft.legs.first)
        #expect(leg.coordinates.first == RouteCoordinate(pin))
        let firstOnPath = try #require(leg.coordinates.dropFirst().first)
        let connector = RouteGeometry.distanceMeters(from: pin, to: firstOnPath.clCoordinate)
        try #require(connector > TrailTracePlan.maximumJoinMeters)
        #expect(leg.snap == .unmapped(.endpointOffNetwork))
        #expect(maker.draft.chosenLegs.first?.hasUncheckedAccess == true, "and written down so")
    }

    @Test("a stroke is not taken while the maker is closed")
    func closedMakerTakesNoStroke() {
        let maker = TrailDraftController(tracing: TrailDraftTracing(tracer: StubTrailStrokeTracer()))
        maker.tracing.isOn.toggle()

        #expect(!maker.trace(Self.stroke([Self.south, Self.north])), "or the haptic would play for it")

        #expect(maker.draft.heldLines.isEmpty)
    }
}
