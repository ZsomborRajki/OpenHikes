//
//  TrailMatcherTransitionTests.swift
//  OpenHikesTests
//
//  Direct tests of ``TrailMatcherGraphIndex/transition(from:to:parameters:)``,
//  with candidates and parameters built by hand. End to end, the emission term
//  can hide a transition term that scores the wrong way round.
//
//  The geometry is a lens: one stem, two arms between the same pair of
//  junctions, one tail. The distances are worked out from the haversine radius
//  ``RouteGeometry`` uses (6 371 008.8 m), never taken from the matcher.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Trail matcher transition scoring")
struct TrailMatcherTransitionTests {
    /// Direct arm: 0.0020° of longitude at latitude 47.63 ≈ 149.88 m.
    private static let directMeters = 149.88
    /// Detour arm: two legs of √(100.08² + 74.93²) ≈ 125.02 m ≈ 250.04 m.
    private static let detourMeters = 250.04
    /// Shallow arm: two legs of √(27.80² + 74.94²) ≈ 79.93 m ≈ 159.85 m,
    /// within the 15 % of the direct arm that the matcher takes for the same
    /// length where it has no distance measured.
    private static let shallowMeters = 159.85

    /// Stem 1→2, two arms 2→4, tail 4→5. The hiker is at junction 2, then at
    /// junction 4.
    private func lensGraph() -> TrailGraph {
        TrailGraph(
            points: [
                1: (47.6300, 12.8580),
                2: (47.6300, 12.8600),
                3: (47.6309, 12.8610),
                4: (47.6300, 12.8620),
                5: (47.6300, 12.8640),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "Stem"),
                FixtureWay(id: 11, through: [2, 4], name: "Direct"),
                FixtureWay(id: 12, through: [2, 3, 4], name: "Detour"),
                FixtureWay(id: 13, through: [4, 5], name: "Tail"),
            ]
        )
    }

    /// The same lens with the second arm bowed only slightly
    /// (``shallowMeters``).
    private func shallowLensGraph() -> TrailGraph {
        TrailGraph(
            points: [
                1: (47.6300, 12.8580),
                2: (47.6300, 12.8600),
                3: (47.63025, 12.8610),
                4: (47.6300, 12.8620),
                5: (47.6300, 12.8640),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "Stem"),
                FixtureWay(id: 11, through: [2, 4], name: "Direct"),
                FixtureWay(id: 12, through: [2, 3, 4], name: "Shallow"),
                FixtureWay(id: 13, through: [4, 5], name: "Tail"),
            ]
        )
    }

    // MARK: - Which arm wins

    /// The arms' errors are equal at an expected distance of 199.96 m, and
    /// every row is about 10 m or more clear of that. None is far beyond 250 m,
    /// where walking back down the stem and out again, a longer path through
    /// the same graph, becomes the best answer.
    @Test(
        "distance evidence selects the arm nearest the expected length",
        arguments: [
            (expected: 150.0, arm: "Direct", other: "Detour"),
            (expected: 190.0, arm: "Direct", other: "Detour"),
            (expected: 215.0, arm: "Detour", other: "Direct"),
            (expected: 250.0, arm: "Detour", other: "Direct"),
        ]
    )
    func expectedDistanceSelectsArm(row: (expected: Double, arm: String, other: String)) throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: row.expected)
        )
        let transition = try #require(scored)

        let expectedLength = row.arm == "Direct" ? Self.directMeters : Self.detourMeters
        #expect(transition.path.trailNames.contains(row.arm))
        #expect(!transition.path.trailNames.contains(row.other))
        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: expectedLength, absoluteTolerance: 1.5))
        #expect(transition.path.trailNames.contains("Stem"))
        #expect(transition.path.trailNames.contains("Tail"))
    }

    @Test("a sparse transition keeps the runner-up as an alternative")
    func sparseTransitionOffersRunnerUp() throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 150)
        )
        let transition = try #require(scored)

        #expect(transition.alternatives.count == 2)
        #expect(transition.alternatives.contains { $0.trailNames.contains("Detour") })
        let runnerUp = try #require(
            transition.alternatives.first { $0.trailNames.contains("Detour") }
        )
        #expect(runnerUp.distanceMeters.isApproximatelyEqual(to: Self.detourMeters, absoluteTolerance: 1.5))
    }

    /// A dense transition asks for one path per endpoint pair, so the long arm
    /// is never built. That is deliberate: fixes a minute apart are no evidence
    /// of a distance, and could pick loops nobody walked.
    @Test("a dense transition never considers the longer arm")
    func denseTransitionIgnoresLongArm() throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 250, isSparse: false)
        )
        let transition = try #require(scored)

        #expect(transition.path.trailNames.contains("Direct"))
        #expect(!transition.path.trailNames.contains("Detour"))
        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: Self.directMeters, absoluteTolerance: 1.5))
        #expect(transition.alternatives.isEmpty)
        #expect(transition.likelihoodMargin == .infinity)
    }

    // MARK: - Reachability

    /// The budget is between the two arms, so the short one wins although it
    /// is 100 m from the expected distance.
    @Test("an arm beyond the reachable budget is not offered")
    func unreachableArmIsFiltered() throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 250, maximum: 200)
        )
        let transition = try #require(scored)

        #expect(transition.path.trailNames.contains("Direct"))
        #expect(!transition.path.trailNames.contains("Detour"))
        // The alternatives start with the chosen path itself.
        #expect(transition.alternatives.count == 1)
        #expect(transition.alternatives.first?.trailNames.contains("Detour") == false)
        #expect(transition.likelihoodMargin == .infinity)
    }

    @Test("no reachable path yields no transition")
    func unreachablePairYieldsNil() throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let transition = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 150, maximum: 100)
        )

        #expect(transition == nil)
    }

    /// A path through nodes is bounded as the router builds it. The one along
    /// the edge is built without asking, so only the filter in `transition`
    /// holds it to the budget.
    @Test("the budget also rejects an over-long walk along one edge")
    func sameEdgeWalkRespectsBudget() throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let edge = try edgeIndex(wayID: 11, in: index)
        let length = index.edges[edge].lengthMeters
        let from = TrailMatcherCandidate(
            edgeIndex: edge,
            projectedCoordinate: index.edgeEndpoints[edge].start,
            offsetMeters: length * 0.1,
            offRouteMeters: 0
        )
        let to = TrailMatcherCandidate(
            edgeIndex: edge,
            projectedCoordinate: index.edgeEndpoints[edge].end,
            offsetMeters: length * 0.9,
            offRouteMeters: 0
        )

        // 0.8 of a 149.88 m edge is 119.9 m, and the way round through the
        // junctions is longer.
        let denied = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 120, maximum: 100, isSparse: false)
        )
        #expect(denied == nil)

        let allowed = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 120, maximum: 130, isSparse: false)
        )
        let transition = try #require(allowed)
        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: length * 0.8, absoluteTolerance: 0.001))
        #expect(transition.path.trailNames == ["Direct"])
    }

    // MARK: - Confidence

    /// The arms differ by 6.2 % of the longer, inside the 15 % that count as
    /// the same length, so the margin is zero and not merely small.
    @Test("indistinguishable arms score no margin without distance evidence")
    func similarArmsAbstainWithoutEvidence() throws {
        var index = TrailMatcherGraphIndex(graph: shallowLensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 150, hasDistanceEvidence: false)
        )
        let transition = try #require(scored)

        #expect(transition.likelihoodMargin == 0)
        #expect(transition.path.trailNames.contains("Direct"))
    }

    /// The margin is the error gap over beta: (9.85 − 0.12) / 30 ≈ 0.32, past
    /// the confidence threshold of ln(1.15) ≈ 0.14.
    @Test("distance evidence turns the same gap into a usable margin")
    func similarArmsScoreMarginWithEvidence() throws {
        var index = TrailMatcherGraphIndex(graph: shallowLensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 150, hasDistanceEvidence: true)
        )
        let transition = try #require(scored)

        #expect(transition.likelihoodMargin > 0.25)
        #expect(transition.likelihoodMargin < 0.40)
        #expect(transition.path.trailNames.contains("Direct"))
    }

    /// The shallow arm is 3.85 m out and the direct one 6.12 m, so the longer
    /// wins by 2.27 m: a margin of 0.076, under the threshold of ln(1.15).
    @Test("a length between two similar arms leaves a sub-threshold margin")
    func betweenSimilarArmsMarginStaysBelowThreshold() throws {
        var index = TrailMatcherGraphIndex(graph: shallowLensGraph())
        let from = try candidate(atEndOf: 10, in: index)
        let to = try candidate(atStartOf: 13, in: index)

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: 156, hasDistanceEvidence: true)
        )
        let transition = try #require(scored)

        #expect(transition.likelihoodMargin > 0.03)
        #expect(transition.likelihoodMargin < 0.14)
        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: Self.shallowMeters, absoluteTolerance: 1.5))
        #expect(transition.path.trailNames.contains("Shallow"))
    }

    // MARK: - Same edge

    @Test("staying on one edge scores the offset difference")
    func sameEdgeTransitionUsesOffsetDifference() throws {
        var index = TrailMatcherGraphIndex(graph: lensGraph())
        let edge = try edgeIndex(wayID: 11, in: index)
        let length = index.edges[edge].lengthMeters
        let from = TrailMatcherCandidate(
            edgeIndex: edge,
            projectedCoordinate: index.edgeEndpoints[edge].start,
            offsetMeters: length * 0.25,
            offRouteMeters: 0
        )
        let to = TrailMatcherCandidate(
            edgeIndex: edge,
            projectedCoordinate: index.edgeEndpoints[edge].end,
            offsetMeters: length * 0.75,
            offRouteMeters: 0
        )

        let scored = index.transition(
            from: from,
            to: to,
            parameters: parameters(expected: length * 0.5, isSparse: false)
        )
        let transition = try #require(scored)

        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: length * 0.5, absoluteTolerance: 0.001))
        #expect(transition.path.trailNames == ["Direct"])
    }
}

private extension TrailMatcherTransitionTests {
    func edgeIndex(
        wayID: Int64,
        in index: TrailMatcherGraphIndex,
        segment: Int = 0
    ) throws -> Int {
        try #require(index.edges.firstIndex { edge in
            edge.id.wayID == wayID && edge.id.segmentIndex == segment
        })
    }

    /// A fix exactly on the end of a way, where the endpoint costs nothing, so
    /// the only distance in the transition is the arm itself.
    func candidate(
        atEndOf wayID: Int64,
        in index: TrailMatcherGraphIndex
    ) throws -> TrailMatcherCandidate {
        let edge = try edgeIndex(wayID: wayID, in: index)
        return TrailMatcherCandidate(
            edgeIndex: edge,
            projectedCoordinate: index.edgeEndpoints[edge].end,
            offsetMeters: index.edges[edge].lengthMeters,
            offRouteMeters: 0
        )
    }

    func candidate(
        atStartOf wayID: Int64,
        in index: TrailMatcherGraphIndex
    ) throws -> TrailMatcherCandidate {
        let edge = try edgeIndex(wayID: wayID, in: index)
        return TrailMatcherCandidate(
            edgeIndex: edge,
            projectedCoordinate: index.edgeEndpoints[edge].start,
            offsetMeters: 0,
            offRouteMeters: 0
        )
    }

    func parameters(
        expected: Double,
        maximum: Double = 3000,
        beta: Double = 30,
        isSparse: Bool = true,
        hasDistanceEvidence: Bool = true
    ) -> TrailMatcherTransitionParameters {
        TrailMatcherTransitionParameters(
            expectedDistance: expected,
            maximumDistance: maximum,
            beta: beta,
            isSparse: isSparse,
            hasDistanceEvidence: hasDistanceEvidence,
            startEndpointTolerance: 4,
            endEndpointTolerance: 4
        )
    }
}
