//
//  TrailDraftTracingTests.swift
//  OpenHikesTests
//
//  The drawing switch, and the queue of strokes behind it.
//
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

    private static func stroke(from south: Double, to north: Double) -> TrailStroke {
        Ground.stroke(through: [Ground.onRidge(south), Ground.onRidge(north)])
    }

    private static let first = stroke(from: 47.7000, to: 47.7050)
    private static let second = stroke(from: 47.7050, to: 47.7100)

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

    // MARK: The switch

    @Test("a tap turns drawing on, and the next turns it off")
    func tapToggles() {
        let tracing = TrailDraftTracing()

        tracing.toggle()
        #expect(tracing.isOn)
        tracing.toggle()
        #expect(!tracing.isOn)
    }

    @Test("a stroke is taken only while drawing is on, and only if it is a line")
    func takesOnlyLinesWhileOn() {
        let tracing = TrailDraftTracing(tracer: StubTrailStrokeTracer(holding: true))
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
        let tracing = TrailDraftTracing(tracer: tracer)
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
        let tracing = TrailDraftTracing(tracer: tracer)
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
        let tracing = TrailDraftTracing(tracer: tracer)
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
        let tracing = TrailDraftTracing(tracer: tracer)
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
        let tracing = TrailDraftTracing(tracer: tracer)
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
        let tracing = TrailDraftTracing()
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
