//
//  TrailDraftTracingTests.swift
//  OpenHikesTests
//
//  The drawing switch, its gate, and the queue of strokes behind it.
//
//  - **The gate is the switch's own.** Drawing is behind OpenHikes Pro, and
//    the button is on the map, where nothing else can ask: a tap without the
//    subscription asks for the paywall and turns nothing on.
//  - **Strokes are read one at a time, in the order they were drawn**, so a
//    second line is put onto its paths after the first has been.
//  - **A stroke read under a mode that has changed is read again**, so an
//    answer about hiking paths never lands on a route that became a drive.
//  - **A stroke that was given up delivers nothing.**
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail draft tracing")
struct TrailDraftTracingTests {
    private typealias Ground = TrailStrokeGround

    /// What the subscription says, changed by a test as a purchase or a
    /// lapse would.
    private final class Subscription {
        var state: MapEntitlementState

        init(_ state: MapEntitlementState) { self.state = state }
    }

    private static func stroke(from south: Double, to north: Double) -> TrailStroke {
        Ground.stroke(through: [Ground.onRidge(south), Ground.onRidge(north)])
    }

    private static let first = stroke(from: 47.7000, to: 47.7050)
    private static let second = stroke(from: 47.7050, to: 47.7100)

    private static func tracing(
        _ subscription: Subscription,
        tracer: StubTrailStrokeTracer? = nil
    ) -> TrailDraftTracing {
        TrailDraftTracing(tracer: tracer) { subscription.state }
    }

    /// Adds `stroke` as one that follows paths.
    @discardableResult private static func add(
        _ stroke: TrailStroke,
        to tracing: TrailDraftTracing,
        into delivered: Delivered
    ) -> Bool {
        tracing.add(stroke) { true } deliver: { trace in
            delivered.traces.append(trace)
        }
    }

    private final class Delivered {
        var traces: [TrailTrace] = []
    }

    // MARK: The gate

    @Test("a subscriber's tap turns drawing on, and the next turns it off")
    func subscriberToggles() {
        let tracing = Self.tracing(Subscription(.entitled))

        #expect(tracing.toggle() == .allow)
        #expect(tracing.isOn)
        #expect(tracing.toggle() == .allow)
        #expect(!tracing.isOn)
    }

    @Test("a tap without the subscription asks for the paywall and turns nothing on")
    func tapWithoutProAsksForThePaywall() {
        let tracing = Self.tracing(Subscription(.notEntitled))
        var asks = 0
        tracing.onUnlockRequested { asks += 1 }

        #expect(tracing.toggle() == .unlock)

        #expect(!tracing.isOn)
        #expect(asks == 1)
    }

    @Test("a tap before the store has answered does nothing")
    func tapBeforeTheStoreAnswersWaits() {
        let tracing = Self.tracing(Subscription(.unknown))
        var asks = 0
        tracing.onUnlockRequested { asks += 1 }

        #expect(tracing.toggle() == .wait)

        #expect(!tracing.isOn)
        #expect(asks == 0)
    }

    @Test("a subscription that lapses while drawing is on still lets it be turned off")
    func lapsedSubscriptionCanTurnOff() {
        let subscription = Subscription(.entitled)
        let tracing = Self.tracing(subscription)
        tracing.toggle()
        subscription.state = .notEntitled

        #expect(tracing.tap == .allow)
        tracing.toggle()

        #expect(!tracing.isOn)
        #expect(tracing.tap == .unlock)
    }

    @Test("a stroke drawn after the subscription lapsed is not read, and drawing goes off")
    func strokeAfterALapseIsRefused() {
        let subscription = Subscription(.entitled)
        let tracer = StubTrailStrokeTracer()
        let tracing = Self.tracing(subscription, tracer: tracer)
        let delivered = Delivered()
        tracing.toggle()
        subscription.state = .notEntitled

        let isTaken = Self.add(Self.first, to: tracing, into: delivered)

        #expect(!isTaken)
        #expect(tracing.pending.isEmpty)
        #expect(!tracing.isOn)
        #expect(tracer.askedCount == 0)
    }

    @Test("a stroke is taken only while drawing is on, and only if it is a line")
    func takesOnlyLinesWhileOn() {
        let tracing = Self.tracing(Subscription(.entitled), tracer: StubTrailStrokeTracer(holding: true))
        let delivered = Delivered()

        #expect(!Self.add(Self.first, to: tracing, into: delivered), "drawing is off")
        #expect(tracing.pending.isEmpty)

        tracing.toggle()
        let slip = Ground.stroke(through: [Ground.onRidge(47.7000), Ground.onRidge(47.7000, eastMeters: 6)])
        #expect(!Self.add(slip, to: tracing, into: delivered), "a slip is no line")
        #expect(tracing.pending.isEmpty)

        #expect(Self.add(Self.first, to: tracing, into: delivered))
        #expect(tracing.pending == [Self.first])
    }

    // MARK: The queue

    @Test("strokes are read in the order they were drawn, each asked once the one before has landed")
    func readsStrokesInOrder() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let tracing = Self.tracing(Subscription(.entitled), tracer: tracer)
        let delivered = Delivered()
        tracing.toggle()

        Self.add(Self.first, to: tracing, into: delivered)
        Self.add(Self.second, to: tracing, into: delivered)
        #expect(tracing.pending == [Self.first, Self.second])
        await settleDelegateHop(until: "the first stroke to be asked about") {
            tracer.askedCount == 1
        }

        tracer.releaseOne()
        await settleDelegateHop(until: "the first route to land") { delivered.traces.count == 1 }
        #expect(tracing.pending == [Self.second])

        await settleDelegateHop(until: "the second stroke to be asked about") {
            tracer.askedCount == 2
        }
        tracer.release()
        await settleDelegateHop(until: "the second route to land") { delivered.traces.count == 2 }

        #expect(tracing.pending.isEmpty)
        #expect(tracer.asked.map(\.stroke) == [Self.first, Self.second])
    }

    @Test("each stroke keeps its own question and its own delivery")
    func eachStrokeKeepsItsOwnQuestion() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let tracing = Self.tracing(Subscription(.entitled), tracer: tracer)
        var landed: [String] = []
        tracing.toggle()

        tracing.add(Self.first) { true } deliver: { _ in landed.append("first") }
        tracing.add(Self.second) { false } deliver: { _ in landed.append("second") }
        tracer.release()
        await settleDelegateHop(until: "both routes to land") { landed.count == 2 }

        #expect(landed == ["first", "second"])
        #expect(tracer.asked.map(\.followingPaths) == [true, false])
    }

    @Test("a stroke read under a mode that changed meanwhile is read again, and lands once")
    func readsAgainUnderAChangedMode() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let tracing = Self.tracing(Subscription(.entitled), tracer: tracer)
        var followsPaths = true
        var landed: [TrailTrace] = []
        tracing.toggle()
        tracing.add(Self.first) { followsPaths } deliver: { landed.append($0) }
        await settleDelegateHop(until: "the stroke to be asked about") { tracer.askedCount == 1 }

        followsPaths = false
        tracer.release()
        await settleDelegateHop(until: "the stroke to land") { !landed.isEmpty }

        #expect(tracer.asked.map(\.followingPaths) == [true, false])
        #expect(landed.count == 1)
        // The answer that landed is the one read under the mode as it is.
        #expect(landed.first?.pieces.map(\.isMatched) == [false])
        #expect(tracing.pending.isEmpty)
    }

    @Test("a stroke given up delivers nothing, and the next one drawn is read")
    func cancelledStrokeDeliversNothing() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let tracing = Self.tracing(Subscription(.entitled), tracer: tracer)
        let delivered = Delivered()
        tracing.toggle()
        Self.add(Self.first, to: tracing, into: delivered)
        await settleDelegateHop(until: "the first stroke to be asked about") {
            tracer.askedCount == 1
        }

        tracing.cancel()
        #expect(tracing.pending.isEmpty)
        Self.add(Self.second, to: tracing, into: delivered)
        tracer.release()
        await settleDelegateHop(until: "the second route to land") { !delivered.traces.isEmpty }

        // The effect that must follow the cancelled stroke's answer has
        // happened, and that answer went nowhere.
        #expect(delivered.traces.count == 1)
        #expect(tracing.pending.isEmpty)
    }

    @Test("turning drawing off leaves a stroke already drawn to land")
    func turningOffKeepsWhatWasDrawn() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let tracing = Self.tracing(Subscription(.entitled), tracer: tracer)
        let delivered = Delivered()
        tracing.toggle()
        Self.add(Self.first, to: tracing, into: delivered)

        tracing.turnOff()
        tracer.release()
        await settleDelegateHop(until: "the route to land") { delivered.traces.count == 1 }

        #expect(!tracing.isOn)
    }

    @Test("with no tracer a stroke is kept as the stops it passes")
    func noTracerKeepsTheStroke() async throws {
        let tracing = Self.tracing(Subscription(.entitled))
        let delivered = Delivered()
        tracing.toggle()

        Self.add(Self.first, to: tracing, into: delivered)
        await settleDelegateHop(until: "the route to land") { delivered.traces.count == 1 }

        let route = try #require(delivered.traces.first).route(between: .apart)
        #expect(route.stops.count == 2)
        let isLoose = route.stops.allSatisfy(\.way.isEmpty)
        #expect(isLoose, "no stretch of it was put on a path")
    }
}
