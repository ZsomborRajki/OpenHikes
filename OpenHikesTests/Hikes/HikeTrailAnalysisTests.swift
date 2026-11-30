//
//  HikeTrailAnalysisTests.swift
//  OpenHikesTests
//
//  One pass over a trail graph, and both breakdowns that come out of it.
//
//  `TrailTagFixtureTests` asks `TrailBreakdownAnalyzer` about a graph handed
//  to it directly, which is the arithmetic. This asks ``HikeTrailAnalysis``,
//  which is what both screens actually call: it resolves the graph through a
//  provider first, and it is where the decision to trust a cache — or to
//  refuse a partial one — lives.
//
//  That path matters more than it did. The hike detail screen runs it once and
//  writes the answer onto the `Hike`, so a wrong `nil` there is a section that
//  is missing until the next open. The community preview has nowhere to store
//  one, so it runs this on every open of a stranger's hike, and a `nil` is two
//  sections that never appear at all.
//
//  Both breakdowns come out of one walk over the graph
//  (`TrailBreakdownAnalyzer.surfaceAndDifficulty`), and each has to be what
//  its own walk would have said.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Hike trail analysis")
struct HikeTrailAnalysisTests {
    private func fixtureRoute() throws -> [RouteCoordinate] {
        let url = try #require(
            Bundle.main.url(
                forResource: UITestTrailTagFixture.gpxName,
                withExtension: "gpx"
            ),
            "the app bundle should carry the GPX fixture UI tests import"
        )
        return try GPXImport.load(from: url).route
    }

    private func fixtureProvider() throws -> BundledTrailGraphProvider {
        try #require(
            BundledTrailGraphProvider(
                fixtureName: UITestTrailTagFixture.trailGraphName
            )
        )
    }

    /// The whole of what either screen asks for, in one call: a route, a
    /// provider, and both halves back.
    @Test("a matched route comes back with both breakdowns")
    func bothBreakdownsAreMeasuredFromOneGraph() async throws {
        let breakdowns = await HikeTrailAnalysis.breakdowns(
            route: try fixtureRoute(),
            provider: try fixtureProvider()
        )

        #expect(!breakdowns.isEmpty)
        let surface = try #require(breakdowns.surface)
        let difficulty = try #require(breakdowns.difficulty)
        #expect(
            surface.surveyedFraction
                >= UITestTrailTagFixture.minimumSurveyedFraction
        )
        #expect(
            difficulty.surveyedFraction
                >= UITestTrailTagFixture.minimumSurveyedFraction
        )
    }

    /// A route of one point is not a route, and walking it would divide by a
    /// length of zero. Both screens hand this straight to the provider, so the
    /// refusal has to be here rather than at either call site.
    @Test("a route too short to walk asks the provider nothing")
    func aDegenerateRouteIsRefusedBeforeTheGraph() async throws {
        let point = try #require(fixtureRoute().first)
        let breakdowns = await HikeTrailAnalysis.breakdowns(
            route: [point],
            provider: try fixtureProvider()
        )

        #expect(breakdowns.isEmpty)
    }

    /// A route that runs nowhere near anything the graph knows about, against
    /// a provider that says its coverage is complete. That combination is the
    /// one case where "not mapped" is a measurement rather than a gap, and
    /// both sections draw it as such: a full bar of ``TrailSurface/unmapped``
    /// with a footnote saying how little of the route was described.
    ///
    /// Worth pinning because the alternative is indistinguishable on screen
    /// from a working analysis, and because the guard in
    /// ``HikeTrailAnalysis`` that produces it — refusing a cache that does not
    /// cover the whole route — exists precisely so this answer is never given
    /// about regions nobody has downloaded. A provider claiming completeness
    /// is what makes it honest here; ``OverpassTrailGraphProvider`` answers
    /// per region, which is why the same route through an undownloaded valley
    /// gets nothing instead.
    @Test("a route the graph does not cover is reported as unmapped")
    func anUncoveredRouteIsMeasuredAsUnmapped() async throws {
        let breakdowns = await HikeTrailAnalysis.breakdowns(
            route: Fixture.ridgeRoute,
            provider: try fixtureProvider()
        )

        let surface = try #require(breakdowns.surface)
        let difficulty = try #require(breakdowns.difficulty)
        #expect(surface.surveyedFraction == 0)
        #expect(difficulty.surveyedFraction == 0)
        #expect(surface.meters(for: .unmapped) == surface.totalMeters)
        #expect(difficulty.meters(for: .unmapped) == difficulty.totalMeters)
    }

    // MARK: - One walk for both

    private static let longitude = 12.8600
    private static let latitudes = [47.6300, 47.6310, 47.6320, 47.6330]

    /// Three ways end to end, due north, each tagged differently for the two
    /// questions: a paved path graded `hiking`, a gravel track with no grade,
    /// and an alpine path with no surface. North of the last is nothing.
    private static func taggedGraph() -> TrailGraph {
        let nodes = latitudes.enumerated().map { index, latitude in
            TrailGraphNode(
                id: Int64(index + 1),
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            )
        }
        func edge(way: Int64, from: Int, sacScale: String?, surface: String?) -> TrailGraphEdge {
            TrailGraphEdge(
                id: TrailGraphEdgeID(wayID: way, segmentIndex: 0),
                fromNodeID: nodes[from].id,
                toNodeID: nodes[from + 1].id,
                lengthMeters: RouteGeometry.distanceMeters(
                    from: nodes[from].coordinate,
                    to: nodes[from + 1].coordinate
                ),
                sacScale: sacScale,
                surface: surface
            )
        }
        return TrailGraph(
            nodes: nodes,
            edges: [
                edge(way: 10, from: 0, sacScale: "hiking", surface: "asphalt"),
                edge(way: 11, from: 1, sacScale: nil, surface: "gravel"),
                edge(way: 12, from: 2, sacScale: "alpine_hiking", surface: nil),
            ]
        )
    }

    /// North over all three ways and on past the last, with a pause across
    /// part of the gravel track, so neither the walk's way stickiness nor
    /// its skipping of a paused leg can differ between the two questions.
    private static let taggedRoute = [47.6300, 47.6307, 47.6313, 47.6318, 47.6326, 47.6337]
        .enumerated()
        .map { index, latitude in
            RouteCoordinate(latitude: latitude, longitude: longitude, boundary: index == 3 ? .paused : nil)
        }

    @Test("both breakdowns from one walk equal each measured by its own")
    func oneWalkEqualsTwo() async throws {
        let graph = Self.taggedGraph()
        let route = Self.taggedRoute
        let surface = try await TrailBreakdownAnalyzer.breakdown(of: TrailSurface.self, route: route, graph: graph)
        let difficulty = try await TrailBreakdownAnalyzer.breakdown(
            of: TrailDifficulty.self,
            route: route,
            graph: graph
        )

        // Not a vacuous match: each tag splits the route several ways, the
        // unmapped stretch past the last way included.
        #expect(surface.shares.count >= 3)
        #expect(difficulty.shares.count >= 3)
        #expect(surface.meters(for: .unmapped) > 0)
        #expect(difficulty.meters(for: .unmapped) > 0)

        let combined = try await TrailBreakdownAnalyzer.surfaceAndDifficulty(route: route, graph: graph)
        Self.expectSameMeasurement(combined.surface, surface)
        Self.expectSameMeasurement(combined.difficulty, difficulty)

        let analyzed = await HikeTrailAnalysis.breakdowns(
            route: route,
            provider: StubTrailGraphProvider(graph: graph)
        )
        Self.expectSameMeasurement(try #require(analyzed.surface), surface)
        Self.expectSameMeasurement(try #require(analyzed.difficulty), difficulty)
    }

    /// The same categories in the same order, each with exactly the same
    /// metres, since both walks add the same samples in the same order. The
    /// total and the fractions are compared to within rounding, because
    /// `TrailBreakdown` sums the total in its dictionary's order, which
    /// differs from one dictionary to the next.
    private static func expectSameMeasurement<Category>(
        _ measured: TrailBreakdown<Category>,
        _ expected: TrailBreakdown<Category>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(measured.shares.map(\.category) == expected.shares.map(\.category), sourceLocation: sourceLocation)
        #expect(measured.shares.map(\.meters) == expected.shares.map(\.meters), sourceLocation: sourceLocation)
        #expect(
            measured.totalMeters.isApproximatelyEqual(to: expected.totalMeters, absoluteTolerance: 1e-6),
            sourceLocation: sourceLocation
        )
        for (lhs, rhs) in zip(measured.shares, expected.shares) {
            #expect(
                lhs.fraction.isApproximatelyEqual(to: rhs.fraction, absoluteTolerance: 1e-9),
                sourceLocation: sourceLocation
            )
        }
    }
}
