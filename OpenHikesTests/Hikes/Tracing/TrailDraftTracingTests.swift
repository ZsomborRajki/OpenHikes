//
//  TrailDraftTracingTests.swift
//  OpenHikesTests
//
//  The drawing switch, and the reader of the lines a maker holds.
//
//  - **Lines are read one at a time, in the order they were drawn**, so a
//    second line is put onto its paths after the first has been.
//  - **Each is asked with the switches as its turn finds them**, and asked
//    again if they change while it is read.
//  - **An answer comes to its own line**, and waits on it while a stop is
//    under a finger.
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

    /// A maker open with drawing on.
    private static func maker(tracer: StubTrailStrokeTracer?) -> TrailDraftController {
        let maker = TrailDraftController(
            router: StubTrailLegRouter(answering: .snapped),
            travelRouters: [.driving: StubTrailLegRouter(answering: .snapped)],
            photos: TrailDraftPhotos(root: Scratch.path()),
            tracing: TrailDraftTracing(tracer: tracer)
        )
        maker.setEditing(true)
        maker.tracing.toggle()
        return maker
    }

    private static func held(_ maker: TrailDraftController) -> [TrailStroke] {
        maker.draft.heldLines.map(\.stroke)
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
        let maker = Self.maker(tracer: StubTrailStrokeTracer(holding: true))

        maker.tracing.toggle()
        maker.trace(Self.first)
        #expect(maker.draft.isEmpty, "drawing is off")
        #expect(Self.held(maker).isEmpty)

        maker.tracing.toggle()
        maker.trace(Ground.stroke(through: [Ground.onRidge(47.7000), Ground.onRidge(47.7000, eastMeters: 6)]))
        #expect(maker.draft.isEmpty, "a slip is no line")
        #expect(Self.held(maker).isEmpty)

        maker.trace(Self.first)
        #expect(Self.held(maker) == [Self.first])
    }

    // MARK: The reader

    @Test("lines are read in the order they were drawn, each asked once the one before has settled")
    func readsLinesInOrder() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)

        maker.trace(Self.first)
        maker.trace(Self.second)
        #expect(Self.held(maker) == [Self.first, Self.second])
        await settleDelegateHop(until: "the first line to be asked about") { tracer.askedCount == 1 }

        tracer.releaseOne()
        await settleDelegateHop(until: "the second line to be asked about") { tracer.askedCount == 2 }
        #expect(Self.held(maker) == [Self.second])
        #expect(maker.draft.legs.map(\.snap) == [.snapped, .routing])

        tracer.release()
        await settleDelegateHop(until: "the second line to settle") { Self.held(maker).isEmpty }

        #expect(maker.draft.legs.map(\.snap) == [.snapped, .snapped])
        #expect(tracer.asked.map(\.stroke) == [Self.first, Self.second])
    }

    @Test("each line is asked with the switches as its turn finds them")
    func eachLineIsAskedInItsTurn() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.first)
        maker.trace(Self.second)
        await settleDelegateHop(until: "the first line to be asked about") { tracer.askedCount == 1 }

        maker.setSnapsToPaths(false)
        tracer.release()
        await settleDelegateHop(until: "both lines to settle") { Self.held(maker).isEmpty }

        #expect(tracer.asked.map(\.stroke) == [Self.first, Self.first, Self.second])
        #expect(tracer.asked.map(\.followingPaths) == [true, false, false])
        #expect(maker.draft.chosenLegs.isEmpty, "the answer read along paths went nowhere")
    }

    @Test("two lines drawn alike are read and settled one after the other")
    func linesAlikeSettleInOrder() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.first)
        maker.trace(Self.first)
        let ids = maker.draft.heldLines.map(\.id)
        await settleDelegateHop(until: "the first line to be asked about") { tracer.askedCount == 1 }

        tracer.releaseOne()
        await settleDelegateHop(until: "the second line to be asked about") { tracer.askedCount == 2 }
        #expect(maker.draft.heldLines.map(\.id) == Array(ids.dropFirst()))

        tracer.release()
        await settleDelegateHop(until: "the second line to settle") { Self.held(maker).isEmpty }
        #expect(maker.draft.waypoints.count == 4)
        #expect(maker.draft.chosenLegs.map(\.coordinates) == [Self.first.coordinates, Self.first.coordinates])
    }

    @Test("answers that land during one drag wait for the finger, and then settle", arguments: [true, false])
    func answersWaitOutADrag(_ lettingGo: Bool) async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        let start = Ground.onRidge(47.6900)
        let moved = Ground.onRidge(47.6910)
        maker.appendWaypoint(at: start, named: "Start")
        maker.trace(Self.first)
        maker.trace(Self.second)
        #expect(maker.beginDrag(ofWaypointAt: 0))
        maker.dragWaypoint(to: moved)

        tracer.release()
        await settleDelegateHop(until: "both lines to be read") {
            maker.draft.heldLines.allSatisfy { $0.found != nil }
        }
        #expect(Self.held(maker) == [Self.first, Self.second])
        #expect(maker.draft.legs.suffix(2).map(\.snap) == [.routing, .routing], "still as they were drawn")

        if lettingGo { maker.endDrag() } else { maker.cancelDrag() }

        #expect(Self.held(maker).isEmpty)
        #expect(maker.draft.waypoints.count == 4)
        #expect(maker.draft.waypoints.first?.routeCoordinate == RouteCoordinate(lettingGo ? moved : start))
        #expect(maker.draft.legs.suffix(2).map(\.snap) == [.snapped, .snapped])
        #expect(tracer.asked.map(\.stroke) == [Self.first, Self.second])
    }

    @Test("an answer waiting for a finger is read again if the mode or the switch changes", arguments: [true, false])
    func answersWaitingAreReadAgain(_ becomingADrive: Bool) async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.first)
        maker.trace(Self.second)
        await settleDelegateHop(until: "the first line to be asked about") { tracer.askedCount == 1 }
        #expect(maker.beginDrag(ofWaypointAt: 0))
        tracer.releaseOne()
        await settleDelegateHop(until: "the second line to be asked about") { tracer.askedCount == 2 }

        if becomingADrive { maker.setTravelMode(.driving) } else { maker.setSnapsToPaths(false) }
        tracer.release()
        await settleDelegateHop(until: "both lines to be read again") { tracer.askedCount == 4 }
        maker.endDrag()
        await settleDelegateHop(until: "both lines to settle") { Self.held(maker).isEmpty }

        #expect(tracer.asked.map(\.stroke) == [Self.first, Self.second, Self.first, Self.second])
        #expect(tracer.asked.map(\.followingPaths) == [true, true, false, false])
        #expect(maker.draft.waypoints.count == 3)
        #expect(maker.draft.chosenLegs.isEmpty, "no footpath is kept")
    }

    @Test("turning drawing off leaves a line already drawn to settle")
    func turningOffKeepsWhatWasDrawn() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer: tracer)
        maker.trace(Self.first)

        maker.tracing.turnOff()
        tracer.release()
        await settleDelegateHop(until: "the line to settle") { Self.held(maker).isEmpty }

        #expect(!maker.tracing.isOn)
        #expect(maker.draft.legs.map(\.snap) == [.snapped])
    }

    @Test("with no tracer a line is kept as the stops it passes")
    func noTracerKeepsTheLine() async {
        let maker = Self.maker(tracer: nil)

        maker.trace(Self.first)
        await settleDelegateHop(until: "the line to settle") { Self.held(maker).isEmpty }

        #expect(maker.draft.waypoints.count == 2)
        #expect(maker.draft.chosenLegs.isEmpty, "no stretch of it was put on a path")
    }
}
