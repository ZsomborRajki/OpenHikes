//
//  HikeTrailAnalysisRegionTests.swift
//  OpenHikesTests
//
//  Which of the trail graph's regions a route's surfaces and grades are
//  measured from. A sparse route, a GPX file with a point every few
//  kilometres, runs through regions it keeps no point in, and the analyzer
//  measures every walked leg along its length: a region left unread is
//  measured as unmapped, and the breakdown is stored on the hike and kept.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail analysis over the regions a route's legs cross")
struct HikeTrailAnalysisRegionTests {
    /// A gravel path across the whole width of ``JunctionFixture/region(_:)``
    /// `step`, through its middle, graded `grade`.
    private static func gravel(inRegion step: Int, grade: String = "hiking") -> TrailGraph {
        let base = Int64(100 * (step + 10))
        return TrailGraph(
            nodes: [
                TrailGraphNode(id: base, coordinate: JunctionFixture.inRegion(step, -3400)),
                TrailGraphNode(id: base + 1, coordinate: JunctionFixture.inRegion(step, 3400)),
            ],
            edges: [
                TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: base, segmentIndex: 0),
                    fromNodeID: base,
                    toNodeID: base + 1,
                    lengthMeters: 6800,
                    sacScale: grade,
                    surface: "gravel",
                    highway: "path"
                ),
            ]
        )
    }

    /// Gravel the whole way across three regions in a row, the middle one
    /// graded a mountain hike.
    private static func provider() -> ScriptedTrailGraph {
        ScriptedTrailGraph(graphs: [
            JunctionFixture.region(-1): gravel(inRegion: -1),
            JunctionFixture.region(0): gravel(inRegion: 0, grade: "mountain_hiking"),
            JunctionFixture.region(1): gravel(inRegion: 1),
        ])
    }

    /// One leg from the middle of the first region to the middle of the
    /// third, with no point in the second.
    private static let sparse = JunctionFixture.line([JunctionFixture.inRegion(-1), JunctionFixture.inRegion(1)])

    @Test("a sparse route's region between two points is read, and its path measured rather than called unmapped")
    func sparseRouteIsMeasuredWhole() async throws {
        let provider = Self.provider()

        let breakdowns = await HikeTrailAnalysis.breakdowns(route: Self.sparse, provider: provider)

        let surface = try #require(breakdowns.surface)
        #expect(surface.meters(for: .unmapped) == 0)
        #expect(surface.surveyedFraction.isApproximatelyEqual(to: 1, absoluteTolerance: 0.001))
        let difficulty = try #require(breakdowns.difficulty)
        #expect(difficulty.meters(for: .mountainHiking) > 6000)
        #expect(provider.fetched == [-1, 0, 1].map(JunctionFixture.region))
    }

    /// The card is stored the first time it is measured, so an answer with a
    /// hole in it would be the hike's for good.
    @Test("a route with a region that could not be fetched is not measured until it can be")
    func partOfAGraphIsNoAnswer() async throws {
        let provider = ScriptedTrailGraph(
            graphs: [
                JunctionFixture.region(-1): Self.gravel(inRegion: -1),
                JunctionFixture.region(0): Self.gravel(inRegion: 0),
                JunctionFixture.region(1): Self.gravel(inRegion: 1),
            ],
            refused: [JunctionFixture.region(1)]
        )

        #expect(await HikeTrailAnalysis.breakdowns(route: Self.sparse, provider: provider) == .empty)
        #expect(provider.asked == [-1, 0, 1].map(JunctionFixture.region), "each region is asked for once")

        provider.comeBack()
        let breakdowns = await HikeTrailAnalysis.breakdowns(route: Self.sparse, provider: provider)

        #expect(try #require(breakdowns.surface).meters(for: .unmapped) == 0)
        #expect(provider.fetched == [-1, 0, 1].map(JunctionFixture.region))
    }

    /// Nothing ever fetches the regions past the budget, so waiting for them
    /// would leave the longest routes with no card.
    @Test("a route with more regions than one may download is measured from those it got")
    func regionsPastTheBudgetAreNotWaitedFor() async throws {
        let budget = ScriptedTrailGraph.maximumPrefetchRegions
        let provider = ScriptedTrailGraph(graphs: [JunctionFixture.region(0): Self.gravel(inRegion: 0)])
        let route = JunctionFixture.line((0...budget).map { JunctionFixture.inRegion($0) })

        let breakdowns = await HikeTrailAnalysis.breakdowns(route: route, provider: provider)

        #expect(provider.fetched.count == budget)
        #expect(try #require(breakdowns.surface).meters(for: .gravel) > 3000)
    }

    /// The map colours the line from the same read.
    @Test("the map colours a sparse route's stretch through a region it keeps no point in")
    func sparseRouteIsColored() async {
        let runs = await HikeTrailAnalysis.difficultyRuns(route: Self.sparse, provider: Self.provider())

        #expect(runs.map(\.category) == [.hiking, .mountainHiking, .hiking])
    }

    /// A pause across a region is a drive or a lift, which the analyzer does
    /// not measure, so nothing is asked for there.
    @Test("a paused leg asks for no region between its ends")
    func pausedLegAsksForItsEnds() async {
        let provider = Self.provider()
        let route = JunctionFixture.line(
            [JunctionFixture.inRegion(-1), JunctionFixture.inRegion(1), JunctionFixture.inRegion(1, 500)],
            pausedAt: [1]
        )

        _ = await HikeTrailAnalysis.breakdowns(route: route, provider: provider)

        #expect(provider.fetched == [-1, 1].map(JunctionFixture.region))
    }

    /// Forty kilometres north and forty east, longer than the junction finder
    /// searches: the analyzer still measures it, so every region it crosses
    /// is read for it.
    @Test("a leg too long to be searched for junctions still has every region it crosses read")
    func longLegIsReadAlong() async {
        let start = JunctionFixture.inRegion(0)
        let end = JunctionFixture.inRegion(0, 40_000, 40_000)
        let provider = ScriptedTrailGraph()

        _ = await HikeTrailAnalysis.breakdowns(route: JunctionFixture.line([start, end]), provider: provider)

        let crossed = TrailGraphCorridor.regions(from: start, to: end, limit: 100)
        #expect(crossed.count > 2, "precondition: the leg runs through regions between its ends")
        #expect(provider.fetched == crossed)
    }
}
