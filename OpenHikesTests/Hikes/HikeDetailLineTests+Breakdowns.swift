//
//  HikeDetailLineTests+Breakdowns.swift
//  OpenHikesTests
//
//  What a hike's screen measures of its line's surfaces and grades is stored
//  on the hike, so a measurement of a line replaced while it was out must
//  not be kept (#1252's review). The screen keys its work on its line's
//  revision, which moves only once the new line has been read, and the old
//  line's answer can land before then. Kept, it stood for the new line: an
//  edit clears both breakdowns, and the new line's own task found them
//  stored and measured nothing.
//
//  Split from `HikeDetailLineTests`, whose body is near its length limit.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeDetailLineTests {
    /// A path along the ridge, gravel underfoot and graded the whole way, so
    /// that the ridge measures as surveyed throughout and the ridge moved
    /// half a degree north as surveyed nowhere.
    static let ridgePath: TrailGraph = {
        let nodes = TrailGraphNode.numbered(Fixture.ridgeRoute.map(\.clCoordinate))
        return TrailGraph(nodes: nodes, ways: [
            FixtureWay(
                id: 1,
                through: nodes.map(\.id),
                highway: "path",
                surface: "gravel",
                sacScale: "hiking"
            ),
        ])
    }()

    /// What the screen measures of `route` along ``ridgePath``.
    private static func measured(_ route: [RouteCoordinate]) async -> HikeTrailBreakdowns {
        await HikeTrailAnalysis.breakdowns(route: route, provider: ScriptedTrailGraph(ridgePath))
    }

    @Test("a measurement of a line replaced while it was out is not stored for the new line")
    func aReplacedLinesMeasurementIsNotStored() async throws {
        let graph = ScriptedTrailGraph(Self.ridgePath)
        graph.readGate.close()
        defer { graph.readGate.open() }
        defer { lineFetches.open() }
        // The premise: the ridge is surveyed, and the moved line is not.
        let ridge = await Self.measured(Fixture.ridgeRoute)
        let moved = await Self.measured(Self.movedRoute)
        try #require((ridge.surface?.surveyedFraction ?? 0) > 0.5, "the ridge's surface is surveyed")
        try #require((ridge.difficulty?.surveyedFraction ?? 0) > 0.5, "and so are its grades")
        try #require((moved.surface?.surveyedFraction ?? 1) < 0.5, "the moved line's surface is not")
        try #require((moved.difficulty?.surveyedFraction ?? 1) < 0.5, "nor are its grades")

        let hike = Fixture.hike(in: container.mainContext, configure: Self.followOff)
        try await RemoteChangeLog.save(container.mainContext, settling: hike)
        await select(hike)
        let window = try host(hike, withHikesList: true, trailGraphProvider: graph)
        defer { window.dismiss() }
        await window.settle(until: "the ridge is being measured") { graph.readGate.isHolding }

        // What *Edit Route* writes: a new line under the same id, its
        // breakdowns cleared, saved at once. Its read is held.
        lineFetches.arm()
        hike.replaceRoute(with: Self.movedRoute)
        hike.distanceMeters = RouteProfile(route: Self.movedRoute).totalDistanceMeters
        hike.surfaceMetersByCategory = [:]
        hike.difficultyMetersByGrade = [:]
        try container.mainContext.save()
        await window.settle(until: "the new line's read is out") { self.lineFetches.isHolding }

        // The ridge's answer lands while the new line is still being read.
        // Past the handed-back graph it is a few points' analysis and a hop
        // to the main actor, which the round trips after it let run: dropped,
        // as it should be, it leaves nothing to wait for by name. Kept, it
        // is stored before the new line lands, and the wait below runs out.
        graph.readGate.open()
        await window.settle(until: "the ridge's graph has been handed back") { graph.reads == 1 }
        await settleDelegateHop()
        lineFetches.open()

        await window.settle(until: "the screen has built its profile on the new line") {
            Self.isOnMovedRoute(self.highlight.coordinate)
        }
        await window.settle(until: "the new line's own measurement is stored") {
            (hike.surfaceBreakdown?.surveyedFraction ?? 1) < 0.5
                && (hike.difficultyBreakdown?.surveyedFraction ?? 1) < 0.5
        }
        #expect(graph.reads == 2, "the new line was measured for itself")
    }
}
