//
//  TrailDraftRoutingTests+Reader.swift
//  OpenHikesTests
//
//  The one reader that asks about the legs that wait: one question at a time,
//  in the order of the drawing, by one reader at a time, for as long as there
//  is a maker.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension TrailDraftRoutingTests {
    /// Numbered spots along one path, south to north.
    private enum Path {
        static let longitude: Double = 12.8317
        static let start: Double = 47.7100
        static let step: Double = 0.0020

        static func spot(_ number: Int) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: start + Double(number) * step, longitude: longitude)
        }

        static func leg(_ from: Int, _ to: Int) -> TrailLegEnds {
            TrailLegEnds(from: TrailWaypoint(coordinate: spot(from)), to: TrailWaypoint(coordinate: spot(to)))
        }
    }

    /// An open maker with stops drawn at `spots`, in one turn: its reader has
    /// not begun.
    private static func maker(
        drawing spots: [Int],
        over router: StubTrailLegRouter
    ) -> TrailDraftController {
        let maker = TrailDraftController(router: router)
        maker.setEditing(true)
        for spot in spots { maker.appendWaypoint(at: Path.spot(spot)) }
        return maker
    }

    private static func untilAsked(_ count: Int, by router: StubTrailLegRouter) async {
        await settleDelegateHop(until: "question \(count) to be out") { await router.askedCount() >= count }
    }

    private static func untilEveryLegIsRouted(on maker: TrailDraftController) async {
        await settleDelegateHop(until: "every leg to be routed") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
    }

    /// Overpass answers a burst with a `429`.
    @Test("a line's legs are asked about one at a time, in the order they are drawn")
    func oneQuestionAtATime() async {
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = Self.maker(drawing: [0, 1, 2, 3], over: router)

        for question in 1...3 {
            await Self.untilAsked(question, by: router)
            await router.releaseOne()
        }

        await Self.untilEveryLegIsRouted(on: maker)
        #expect(await router.mostOutAtOnce == 1)
        #expect(await router.askedEnds() == [Path.leg(0, 1), Path.leg(1, 2), Path.leg(2, 3)])
    }

    /// The legs behind it have waited longer, but this is the one the hiker is
    /// at. The question it was put into is out by then, and its answer is about
    /// no leg.
    @Test("a stop put in ahead of legs that wait is asked about before them")
    func theFirstLegInTheDrawingIsNext() async {
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = Self.maker(drawing: [0, 2, 3, 4], over: router)
        await Self.untilAsked(1, by: router)

        maker.addStop(at: Path.spot(1), preferringLeg: Path.leg(0, 2))
        await router.release()

        await Self.untilEveryLegIsRouted(on: maker)
        #expect(maker.draft.legs.count == 4)
        #expect(await router.askedEnds() == [
            Path.leg(0, 2), Path.leg(0, 1), Path.leg(1, 2), Path.leg(2, 3), Path.leg(3, 4),
        ])
    }

    /// The switch stands for whatever cancels a reader. A cancelled one must
    /// neither ask nor say there is no reader, or the next edit would start a
    /// second beside the one at work.
    @Test("a cancelled reader leaves the one after it alone, its question out or not", arguments: [false, true])
    func aCancelledReader(isAsking: Bool) async throws {
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = Self.maker(drawing: [0, 1], over: router)
        let cancelled = try #require(maker.routingReader)
        if isAsking { await Self.untilAsked(1, by: router) }

        maker.setSnapsToPaths(false)
        maker.setSnapsToPaths(true)
        let legsAsked = isAsking ? 2 : 1
        await Self.untilAsked(legsAsked, by: router)
        let reader = try #require(maker.routingReader)

        // The cancelled reader's question is the one that has waited longest.
        if isAsking { await router.releaseOne() }
        await settleDelegateHop(until: "the cancelled reader to end") {
            await cancelled.value
            return true
        }
        #expect(maker.routingReader == reader)
        #expect(maker.draft.legs.map(\.snap) == [.routing], "its answer is not taken")

        maker.appendWaypoint(at: Path.spot(2))
        await router.release()
        await Self.untilEveryLegIsRouted(on: maker)
        #expect(await router.askedCount() == legsAsked + 1, "and the leg added after it once")
    }

    @Test("a maker let go while a question is out is not kept by it, and asks nothing more")
    func aQuestionDoesNotKeepTheMaker() async throws {
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        var maker: TrailDraftController? = Self.maker(drawing: [0, 1, 2], over: router)
        let reader = try #require(maker?.routingReader)
        await Self.untilAsked(1, by: router)

        weak let released = maker
        maker = nil
        #expect(released == nil)

        await router.release()
        await reader.value
        #expect(await router.askedCount() == 1)
    }
}
