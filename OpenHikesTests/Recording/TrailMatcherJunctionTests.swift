//
//  TrailMatcherJunctionTests.swift
//  OpenHikesTests
//
//  Matching over three hand-drawn shapes whose answer the transition term
//  decides: a Y fork, a pair of trails 10 m apart, and a switchback. Ten metres
//  is within a good fix's own error, so the emission term alone puts some
//  fixes on the wrong path.
//
//  The matcher does lose the switchback's turn. That is asserted as it behaves
//  today, not endorsed.
//
//  Every expected answer is worked out from the geometry, never taken from a
//  run.

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail matcher junctions")
struct TrailMatcherJunctionTests {
    private let point = FixtureFix(elevation: 600, climbs: true)

    // MARK: - Parallel trails 10 m apart

    /// Two trails leaving one junction and running east 10 m apart: the upper
    /// at 47.63009, the lower at 47.63000.
    private func parallelPairGraph() -> TrailGraph {
        TrailGraph(
            points: [
                1: (47.630045, 12.8598),
                2: (47.63009, 12.8600),
                3: (47.63009, 12.8620),
                4: (47.63000, 12.8600),
                5: (47.63000, 12.8620),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2, 3], name: "Upper Trail"),
                FixtureWay(id: 20, through: [1, 4, 5], name: "Lower Trail"),
            ]
        )
    }

    /// The third fix strays 5.6 m south, past the midline, so on that fix alone
    /// the lower trail is the likelier by 0.09 nats. Only the transition term
    /// rejects it: switching trails and back means returning to the junction,
    /// 90 m west, and coming out again, against an expected 30 m.
    @Test("a hiker on the upper of two trails 10 m apart stays on it")
    func upperOfParallelPairWins() {
        let points = [
            point(47.630092, 12.8602, at: 0),
            point(47.630084, 12.8606, at: 60),
            point(47.630040, 12.8610, at: 120),
            point(47.630095, 12.8614, at: 180),
            point(47.630090, 12.8618, at: 240),
        ]

        let result = TrailMatcher.match(points: points, graph: parallelPairGraph())

        #expect(result.matchedTrailName == "Upper Trail")
        #expect(result.currentTrail?.name == "Upper Trail")
        #expect(result.matchedLegCount == 4)
        #expect(result.ambiguousLegs.isEmpty)
        // A metre of tolerance still excludes the lower trail, 10 m away, and
        // the junction, 5 m south.
        #expect(result.points.allSatisfy { $0.latitude.isApproximatelyEqual(to: 47.63009, absoluteTolerance: 0.00001) })
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
    }

    /// The same walk on the other trail, so that neither answer can come from
    /// the order of the ways or of their names.
    @Test("a hiker on the lower of two trails 10 m apart stays on it")
    func lowerOfParallelPairWins() {
        let points = [
            point(47.630002, 12.8602, at: 0),
            point(47.629994, 12.8606, at: 60),
            point(47.630050, 12.8610, at: 120),
            point(47.630005, 12.8614, at: 180),
            point(47.630000, 12.8618, at: 240),
        ]

        let result = TrailMatcher.match(points: points, graph: parallelPairGraph())

        #expect(result.matchedTrailName == "Lower Trail")
        #expect(result.currentTrail?.name == "Lower Trail")
        #expect(result.matchedLegCount == 4)
        #expect(result.points.allSatisfy { $0.latitude.isApproximatelyEqual(to: 47.63000, absoluteTolerance: 0.00001) })
    }

    // MARK: - Y fork

    /// A stem running north into a junction that splits north-east and
    /// north-west.
    private func forkGraph() -> TrailGraph {
        TrailGraph(
            points: [
                1: (47.6290, 12.8600),
                2: (47.6300, 12.8600),
                3: (47.6310, 12.8620),
                4: (47.6310, 12.8580),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "Stem"),
                FixtureWay(id: 11, through: [2, 3], name: "East Branch"),
                FixtureWay(id: 12, through: [2, 4], name: "West Branch"),
            ]
        )
    }

    /// Three of the four legs name the east branch and two name the stem, so
    /// the walk is an east-branch walk.
    @Test("a fork walked east is drawn east")
    func eastBranchOfForkWins() {
        let points = [
            point(47.6292, 12.8600, at: 0),
            point(47.6298, 12.8600, at: 60),
            point(47.6302, 12.8604, at: 120),
            point(47.6306, 12.8612, at: 180),
            point(47.6309, 12.8618, at: 240),
        ]

        let result = TrailMatcher.match(points: points, graph: forkGraph())

        #expect(result.matchedTrailName == "East Branch")
        #expect(result.currentTrail?.name == "East Branch")
        #expect(result.matchedLegCount == 4)
        #expect(result.ambiguousLegs.isEmpty)
        #expect(result.points.allSatisfy { $0.longitude >= 12.8600 - 0.000001 })
        // The walk only went north, and a leg drawn round the wrong branch
        // would have to come back down.
        #expect(zip(result.points, result.points.dropFirst()).allSatisfy { earlier, later in
            later.latitude >= earlier.latitude - 0.000001
        })
    }

    /// The mirror image, so that neither answer can come from the order of the
    /// ways or of their names.
    @Test("a fork walked west is drawn west")
    func westBranchOfForkWins() {
        let points = [
            point(47.6292, 12.8600, at: 0),
            point(47.6298, 12.8600, at: 60),
            point(47.6302, 12.8596, at: 120),
            point(47.6306, 12.8588, at: 180),
            point(47.6309, 12.8582, at: 240),
        ]

        let result = TrailMatcher.match(points: points, graph: forkGraph())

        #expect(result.matchedTrailName == "West Branch")
        #expect(result.currentTrail?.name == "West Branch")
        #expect(result.matchedLegCount == 4)
        #expect(result.points.allSatisfy { $0.longitude <= 12.8600 + 0.000001 })
    }

    // MARK: - Switchback

    /// A hairpin: north up one arm to an apex at 47.6309, then back south down
    /// a second arm 30 m to the east at its foot.
    private func switchbackGraph() -> TrailGraph {
        TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6309, 12.8600),
                3: (47.6300, 12.8604),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "West Zag"),
                FixtureWay(id: 11, through: [2, 3], name: "East Zag"),
            ]
        )
    }

    /// The six fixes: three up the west arm at 10 %, 50 % and 85 % of its
    /// length, three down the east arm at 30 %, 60 % and 90 % of its.
    private func switchbackWalk() -> [RecordingPoint] {
        [
            point(47.630090, 12.860000, at: 0),
            point(47.630450, 12.860000, at: 60),
            point(47.630765, 12.860000, at: 120),
            point(47.630630, 12.860120, at: 180),
            point(47.630360, 12.860240, at: 240),
            point(47.630090, 12.860360, at: 300),
        ]
    }

    /// The fixes either side of the hairpin are 17.5 m apart in a straight line
    /// and 46.3 m along the trail: 15.0 m up to the apex and 31.3 m back down.
    /// Asked directly, the matcher does route over the apex, so what the walk
    /// below loses is not lost in the routing.
    @Test("the leg across a switchback apex routes over the apex node")
    func switchbackTransitionCrossesApex() throws {
        var index = TrailMatcherGraphIndex(graph: switchbackGraph())
        let westEdge = try #require(index.edges.firstIndex { edge in
            edge.id.wayID == 10
        })
        let eastEdge = try #require(index.edges.firstIndex { edge in
            edge.id.wayID == 11
        })
        let from = TrailMatcherCandidate(
            edgeIndex: westEdge,
            projectedCoordinate: CLLocationCoordinate2D(
                latitude: 47.630765,
                longitude: 12.8600
            ),
            offsetMeters: index.edges[westEdge].lengthMeters * 0.85,
            offRouteMeters: 0
        )
        let to = TrailMatcherCandidate(
            edgeIndex: eastEdge,
            projectedCoordinate: CLLocationCoordinate2D(
                latitude: 47.630630,
                longitude: 12.860120
            ),
            offsetMeters: index.edges[eastEdge].lengthMeters * 0.3,
            offRouteMeters: 0
        )

        let scored = index.transition(
            from: from,
            to: to,
            parameters: TrailMatcherTransitionParameters(
                expectedDistance: 17.5,
                maximumDistance: 226,
                beta: 30,
                isSparse: false,
                hasDistanceEvidence: false,
                startEndpointTolerance: 8,
                endEndpointTolerance: 8
            )
        )
        let transition = try #require(scored)

        #expect(transition.path.coordinates.contains { coordinate in
            coordinate.latitude.isApproximatelyEqual(to: 47.6309, absoluteTolerance: 0.000001)
                && coordinate.longitude.isApproximatelyEqual(to: 12.8600, absoluteTolerance: 0.000001)
        })
        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: 46.35, absoluteTolerance: 1.5))
        #expect(transition.path.trailNames.sorted() == ["East Zag", "West Zag"])
    }

    /// At the hairpin the right state is behind for a moment in the forward
    /// Viterbi score, which the confidence rule reads: staying on the first arm
    /// explains a 17.5 m step better than 46.3 m round the apex does. So both
    /// legs at the turn fall below the margin and are drawn as recorded.
    ///
    /// Only the first of them declined a trail long enough to ask about
    /// (``TrailMatcher/minimumDeclinedDetourMeters``): 46.3 m against 17.5 m.
    @Test("a switchback loses its apex but is offered for review")
    func switchbackApexIsOfferedForReview() throws {
        let points = switchbackWalk()

        let result = TrailMatcher.match(points: points, graph: switchbackGraph())

        // The line stops at the highest fix, short of the apex at 47.6309.
        let highest = try #require(result.points.map(\.latitude).max())
        #expect(highest.isApproximatelyEqual(to: 47.630765, absoluteTolerance: 0.000001))
        #expect(result.matchedLegCount == 3)
        #expect(!RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(result.legs[2].trailNames.isEmpty)
        #expect(result.legs[3].trailNames.isEmpty)
        #expect(!result.legs[2].isBridged)
        #expect(!result.legs[3].isBridged)
        #expect(result.legs[0].trailNames == ["West Zag"])
        #expect(result.legs[4].trailNames == ["East Zag"])
        #expect(result.currentTrail?.name == "East Zag")
        #expect(result.matchedTrailName == "West Zag")

        #expect(result.ambiguousLegs.count == 1)
        let ambiguity = try #require(result.ambiguousLegs.first)
        let alternative = try #require(ambiguity.alternatives.first)
        #expect(alternative.points.contains { drawn in
            drawn.latitude.isApproximatelyEqual(to: 47.6309, absoluteTolerance: 0.000001)
                && drawn.longitude.isApproximatelyEqual(to: 12.8600, absoluteTolerance: 0.000001)
        })
        #expect(alternative.trailNames == ["East Zag", "West Zag"])
        let offeredMeters = RouteGeometry.lengthMeters(of: alternative.points.map(\.coordinate))
        #expect(offeredMeters.isApproximatelyEqual(to: 46.35, absoluteTolerance: 1.5))

        let sections = RouteReviewSection.sections(in: result)
        let ambiguous = sections.filter { section in section.kind == .ambiguous }
        #expect(ambiguous.count == 1)
        let section = try #require(ambiguous.first)
        #expect(section.defaultChoice == .gps)
        let assembly = try #require(RouteAssembly.saved(from: result, sections: sections))
        let check = try #require(assembly.checks.first { $0.id == section.id })
        #expect(check.availableChoices == [.gps, .alternative(0)])
    }

    @Test("a switchback stays inside its own two arms")
    func switchbackStaysWithinItsArms() {
        let result = TrailMatcher.match(
            points: switchbackWalk(),
            graph: switchbackGraph()
        )

        #expect(result.points.allSatisfy { drawn in
            drawn.longitude >= 12.8600 - 0.000001
                && drawn.longitude <= 12.8604 + 0.000001
        })
        #expect(result.points.allSatisfy { drawn in
            drawn.latitude <= 47.6309 + 0.000001
        })
        #expect(result.points.count == 6)
    }
}
