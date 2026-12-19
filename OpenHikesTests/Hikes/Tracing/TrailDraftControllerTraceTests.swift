//
//  TrailDraftControllerTraceTests.swift
//  OpenHikesTests
//
//  A stroke handed to the maker, as far as the route it leaves: asked with
//  the route's ends and the maker's own switches, put on the line as one
//  edit, written down, and never left behind by a maker that closed.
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
        maker.tracing.toggle()
        return maker
    }

    @Test("a stroke on an empty route fills the start and the destination with the way between")
    func strokeFillsTheRoute() async {
        let tracer = StubTrailStrokeTracer()
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = Self.maker(tracer: tracer, router: router)
        let stroke = Self.stroke([Self.south, Self.north])

        maker.trace(stroke)
        #expect(maker.tracing.pending == [stroke])
        await settleDelegateHop(until: "the drawn line to reach the route") { maker.draft.waypoints.count == 2 }

        #expect(maker.tracing.pending.isEmpty)
        #expect(maker.draft.canBeSaved)
        #expect(maker.draft.legs.map(\.snap) == [.snapped])
        #expect(maker.draft.legs.first?.coordinates == stroke.coordinates)
        #expect(tracer.asked.map(\.followingPaths) == [true])
        // Nothing left for the router: the way is the one drawn.
        await TrailDraftRoutingTests.routeAFollowingLeg(to: Ground.onRidge(47.7150), on: maker)
        #expect(await router.askedCount() == 1, "only the leg added by hand was asked about")
    }

    @Test("a second stroke begun where the first ended goes on from it")
    func secondStrokeContinues() async throws {
        let tracer = StubTrailStrokeTracer()
        let maker = Self.maker(tracer: tracer)

        maker.trace(Self.stroke([Self.south, Self.middle]))
        maker.trace(Self.stroke([Ground.onRidge(47.7051, eastMeters: 10), Self.north]))
        await settleDelegateHop(until: "both lines to reach the route") { maker.tracing.pending.isEmpty }

        #expect(maker.draft.waypoints.count == 3)
        #expect(maker.draft.legs.map(\.snap) == [.snapped, .snapped])
        // Asked only once the first had landed, with the end it left.
        let second = try #require(tracer.asked.last)
        #expect(second.ends.pointsBefore == 2)
        #expect(second.ends.start == RouteCoordinate(Self.middle))
    }

    @Test("with Follow Paths off a stroke is asked to keep to the finger")
    func followPathsOffKeepsTheFinger() async {
        let tracer = StubTrailStrokeTracer()
        let maker = Self.maker(tracer: tracer)
        maker.setSnapsToPaths(false)

        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the drawn line to reach the route") { maker.draft.waypoints.count == 2 }

        #expect(tracer.asked.map(\.followingPaths) == [false])
        #expect(maker.draft.legs.map(\.snap) == [.freehand])
    }

    @Test("with no router for the mode a stroke is asked to keep to the finger")
    func noRouterKeepsTheFinger() async {
        let tracer = StubTrailStrokeTracer()
        let maker = Self.maker(tracer: tracer, router: nil)

        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the drawn line to reach the route") { maker.draft.waypoints.count == 2 }

        #expect(tracer.asked.map(\.followingPaths) == [false])
    }

    @Test("the drawn way is written down with the stops")
    func drawnWayIsPersisted() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = Self.maker(tracer: StubTrailStrokeTracer(), store: store)
        let stroke = Self.stroke([Self.south, Self.north])

        maker.trace(stroke)
        await settleDelegateHop(until: "the drawn line to reach the route") { maker.draft.waypoints.count == 2 }

        let stored = store.load()
        #expect(stored.waypoints.count == 2)
        #expect(stored.chosenLegs.map(\.coordinates) == [stroke.coordinates])
    }

    @Test("a maker that closed before a stroke's route landed takes nothing from it")
    func closedMakerTakesNothing() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the stroke to be asked about") { tracer.askedCount == 1 }

        maker.setEditing(false)
        #expect(maker.tracing.pending.isEmpty)
        #expect(!maker.tracing.isOn, "the next opening pans")
        tracer.release()
        // The effect that must follow the abandoned answer: a stroke drawn
        // after it is read and lands.
        maker.setEditing(true)
        maker.tracing.toggle()
        maker.trace(Self.stroke([Self.middle, Self.north]))
        await settleDelegateHop(until: "the later line to reach the route") { maker.draft.waypoints.count == 2 }

        #expect(maker.draft.waypoints.first?.routeCoordinate == RouteCoordinate(Self.middle))
    }

    @Test("a discarded drawing takes nothing from a stroke still being read")
    func discardedDrawingTakesNothing() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.stroke([Self.south, Self.north]))
        await settleDelegateHop(until: "the stroke to be asked about") { tracer.askedCount == 1 }

        maker.discard()
        tracer.release()
        maker.trace(Self.stroke([Self.middle, Self.north]))
        await settleDelegateHop(until: "the later line to reach the route") { maker.draft.waypoints.count == 2 }

        #expect(maker.draft.waypoints.first?.routeCoordinate == RouteCoordinate(Self.middle))
    }

    @Test("a stroke is not taken while the maker is closed")
    func closedMakerTakesNoStroke() {
        let maker = TrailDraftController(tracing: TrailDraftTracing(tracer: StubTrailStrokeTracer()))
        maker.tracing.toggle()

        maker.trace(Self.stroke([Self.south, Self.north]))

        #expect(maker.tracing.pending.isEmpty)
    }
}
