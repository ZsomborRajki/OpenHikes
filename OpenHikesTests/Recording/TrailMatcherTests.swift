//
//  TrailMatcherTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail matcher")
struct TrailMatcherTests {
    private let point = FixtureFix(elevation: 600, climbs: true)

    /// The same points with the provenance marking stripped, for the
    /// assertions that are about geometry.
    ///
    /// A leg the matcher abstained across still hands back the raw fixes — but
    /// when nothing was observed between them, the straight line joining them
    /// is an inference and is marked as one. That marking is asserted on its
    /// own; comparing it here would only make every geometry expectation also
    /// an expectation about ``TrailMatcher/isGap(from:to:)``.
    private func measured(_ points: [RecordingPoint]) -> [RecordingPoint] {
        points.map { point in
            var stripped = point
            stripped.flags.remove(.inferred)
            return stripped
        }
    }

    /// ``TrailGraph/fork``, and the length of the way through it by the north.
    private func forkedGraph() -> (
        graph: TrailGraph,
        northDistance: Double
    ) {
        let northIDs: Set<Int64> = [10, 11, 13]
        let distance = TrailGraph.fork.edges
            .filter { northIDs.contains($0.id.wayID) }
            .reduce(0) { $0 + $1.lengthMeters }
        return (.fork, distance)
    }
}

extension TrailMatcherTests {
    @Test("dense noisy fixes snap onto named trail geometry")
    func denseTraceSnaps() {
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6306, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Ridge Path")]
        )
        let points = [
            point(47.6300, 12.86010, at: 0),
            point(47.6302, 12.86010, at: 10),
            point(47.6304, 12.86010, at: 20),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.matchedLegCount == 2)
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(result.matchedTrailName == "Ridge Path")
        #expect(result.currentTrail?.name == "Ridge Path")
        #expect(result.points.allSatisfy { point in
            point.longitude.isApproximatelyEqual(to: 12.8600, absoluteTolerance: 0.00001)
        })
    }

    @Test("pedometer distance selects the plausible path through a sparse gap")
    func pedometerConstrainsGap() {
        let fixture = forkedGraph()
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.6300, 12.8640, at: 720, accuracy: 5),
        ]

        let result = TrailMatcher.match(
            points: points,
            graph: fixture.graph,
            gapDistances: [1: fixture.northDistance]
        )

        #expect(result.matchedLegCount == 1)
        #expect(result.ambiguousLegs.isEmpty)
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(result.points.map(\.latitude).max() ?? 0 > 47.633)
    }

    @Test("similar paths through a sparse gap stay raw without distance evidence")
    func ambiguousGapAbstains() throws {
        let fixture = forkedGraph()
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.6300, 12.8640, at: 720, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: fixture.graph)

        #expect(result.matchedLegCount == 0)
        #expect(result.ambiguousLegs.count == 1)
        #expect(result.currentTrail == nil)
        #expect(!RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(measured(result.points) == points)
        #expect(result.points.last?.flags.contains(.inferred) == true)
        let ambiguity = try #require(result.ambiguousLegs.first)
        #expect(ambiguity.alternatives.count >= 2)
        let alternative = try #require(ambiguity.alternatives.first)
        let resolved = result.points(
            resolving: [
                ambiguity.index: .alternative(alternative.id)
            ]
        )
        #expect(resolved != points)
        #expect(resolved.first?.coordinate.latitude == points.first?.latitude)
        #expect(resolved.first?.coordinate.longitude == points.first?.longitude)
        #expect(resolved.last?.coordinate.latitude == points.last?.latitude)
        #expect(resolved.last?.coordinate.longitude == points.last?.longitude)
        #expect(
            measured(
                result.points(
                    resolving: [ambiguity.index: .gps]
                )
            ) == points
        )
    }

    @Test("parallel sparse candidates remain ambiguous")
    func parallelSparseTrailsAbstain() {
        let graph = TrailGraph(
            points: [
                1: (47.6299, 12.8500),
                2: (47.6299, 12.8700),
                3: (47.6301, 12.8500),
                4: (47.6301, 12.8700),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "South Trail"),
                FixtureWay(id: 20, through: [3, 4], name: "North Trail"),
            ]
        )
        let points = [
            point(47.6300, 12.8580, at: 0, accuracy: 30),
            point(47.6300, 12.8620, at: 720, accuracy: 30),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.matchedLegCount == 0)
        #expect(result.ambiguousLegs.count == 1)
        #expect(measured(result.points) == points)
    }

    @Test("disconnected sparse candidates do not invent a reviewable ambiguity")
    func disconnectedSparseCandidatesAreNotAmbiguous() {
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6310, 12.8600),
                3: (47.6500, 12.9000),
                4: (47.6510, 12.9000),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "West Trail"),
                FixtureWay(id: 20, through: [3, 4], name: "East Trail"),
            ]
        )
        let points = [
            point(47.6305, 12.8600, at: 0, accuracy: 5),
            point(47.6505, 12.9000, at: 720, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.ambiguousLegs.isEmpty)
        #expect(measured(result.points) == points)
    }

    @Test("pedometer evidence can select a same-edge turnaround")
    func sameEdgeTurnaroundUsesDistanceEvidence() {
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6310, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Out and Back Trail")]
        )
        let points = [
            point(47.6303, 12.8600, at: 0, accuracy: 5),
            point(47.6304, 12.8600, at: 720, accuracy: 5),
        ]
        let expectedDistance =
            RouteGeometry.distanceMeters(
                from: graph.nodes[0].coordinate,
                to: points[0].coordinate
            )
            + RouteGeometry.distanceMeters(
                from: graph.nodes[0].coordinate,
                to: points[1].coordinate
            )

        let result = TrailMatcher.match(
            points: points,
            graph: graph,
            gapDistances: [1: expectedDistance]
        )

        #expect(result.matchedLegCount == 1)
        #expect(result.ambiguousLegs.isEmpty)
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
        #expect(result.points.count > 2)
        #expect(result.points.map(\.latitude).min() == 47.6300)
    }

    @Test("projection and matching take the short path across the antimeridian")
    func antimeridianTrace() {
        let graph = TrailGraph(
            points: [
                1: (-17.7000, 179.95),
                2: (-17.7100, -179.95),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Date Line Trail")]
        )
        let points = [
            point(-17.6999, 179.95, at: 0, accuracy: 20),
            point(-17.7099, -179.95, at: 5000, accuracy: 20),
        ]

        let result = TrailMatcher.match(
            points: points,
            graph: graph,
            gapDistances: [1: 10_700]
        )

        #expect(result.matchedLegCount == 1)
        #expect(result.points.allSatisfy { abs($0.longitude) > 170 })
    }

    // MARK: Unobserved stretches

    @Test("a deliberate pause is not an unobserved gap")
    func resumedLegIsNotAGap() {
        let before = point(47.6300, 12.8600, at: 0)
        var after = point(47.6300, 12.8640, at: 3600)
        after.flags.insert(.resumed)

        #expect(!TrailMatcher.isGap(from: before, to: after))
        #expect(TrailMatcher.isGap(from: before, to: point(47.6300, 12.8640, at: 3600)))
    }

    @Test("a stretch shorter than the gap thresholds is still a measurement")
    func shortLegIsNotAGap() {
        let before = point(47.6300, 12.8600, at: 0)
        let after = point(47.6300, 12.8610, at: 120)

        #expect(!TrailMatcher.isGap(from: before, to: after))
    }

    @Test("a trail bridged across a gap is drawn but marked as inferred")
    func bridgedGapIsMarkedInferred() {
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6300, 12.8640),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Ridge Path")]
        )
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.6300, 12.8640, at: 900, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.matchedLegCount == 1)
        let leg = result.legs.first
        #expect(leg?.isInferred == true)
        #expect(leg?.isBridged == true)
        #expect(leg?.unobservedDuration == 900)
        // The anchor the leg starts from was measured; everything drawn from
        // there to the far fix was not.
        #expect(result.points.first?.flags.contains(.inferred) == false)
        #expect(result.points.dropFirst().allSatisfy { point in
            point.flags.contains(.inferred)
        })
    }

    @Test("choosing GPS across a gap is still reported as inferred")
    func rawChoiceAcrossAGapStaysInferred() throws {
        let fixture = forkedGraph()
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.6300, 12.8640, at: 720, accuracy: 5),
        ]

        let result = TrailMatcher.match(points: points, graph: fixture.graph)
        let leg = try #require(result.legs.first)

        #expect(leg.isInferred)
        #expect(!leg.isBridged)
        #expect(leg.rawPoints.last?.flags.contains(.inferred) == true)
        #expect(leg.rawPoints.first?.flags.contains(.inferred) == false)
    }

    @Test("an unevidenced gap wider than the bridge cap is not routed")
    func unevidencedGapBeyondTheCapAbstains() {
        // A trail that does connect the two fixes, but only over roughly
        // 11 km — past what a shortest path can claim without evidence.
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.7300, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Long Valley Trail")]
        )
        let points = [
            point(47.6300, 12.8600, at: 0, accuracy: 5),
            point(47.7300, 12.8600, at: 7200, accuracy: 5),
        ]

        let unevidenced = TrailMatcher.match(points: points, graph: graph)
        #expect(unevidenced.matchedLegCount == 0)
        #expect(unevidenced.legs.first?.isBridged == false)

        // The pedometer vouching for the length is what makes the same search
        // worth doing.
        let evidenced = TrailMatcher.match(
            points: points,
            graph: graph,
            gapDistances: [1: 11_100]
        )
        #expect(evidenced.matchedLegCount == 1)
        #expect(evidenced.legs.first?.isInferred == true)
        #expect(evidenced.legs.first?.isBridged == true)
    }

    // MARK: Candidate search

    // The candidate search narrows the graph with a uniform grid before
    // projecting. A grid's failure mode is silent: it hides an edge the
    // exhaustive scan would have found, and matching quietly falls back to the
    // raw trace. These cover the cases where its bookkeeping could do that.

    @Test("a poor fix searches beyond one grid cell")
    func wideSearchRadiusSpansCells() {
        // Accuracy 100 gives a 300 m search radius, so the fix and the trail
        // sit in different cells: the query has to widen with the radius
        // rather than trusting the cell the fix landed in.
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6320, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Wide Trail")]
        )
        let points = [
            point(47.6302, 12.8620, at: 0, accuracy: 100),
            point(47.6307, 12.8620, at: 60, accuracy: 100),
            point(47.6312, 12.8620, at: 120, accuracy: 100),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.matchedTrailName == "Wide Trail")
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
    }

    @Test("a segment longer than the grid's reach is still found")
    func edgeLongerThanGridReachStillMatches() {
        // One kilometre between OSM nodes puts this edge past the half-length
        // the grid will bucket, so it can only be found on the always-scanned
        // path.
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6390, 12.8600),
            ],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Long Straight")]
        )
        let points = [
            point(47.6320, 12.86012, at: 0),
            point(47.6325, 12.86012, at: 60),
            point(47.6330, 12.86012, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.matchedTrailName == "Long Straight")
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
    }

    @Test("a walk far from the graph's first edge still matches")
    func matchesFarFromGridOrigin() {
        // Grid cells are laid out around the first edge's start. A walk twenty
        // kilometres away exercises the shared frame at the range where its
        // scale error would show up.
        let graph = TrailGraph(
            points: [
                1: (47.6300, 12.8600),
                2: (47.6320, 12.8600),
                3: (47.6300, 13.1265),
                4: (47.6320, 13.1265),
            ],
            ways: [
                FixtureWay(id: 10, through: [1, 2], name: "Near Trail"),
                FixtureWay(id: 11, through: [3, 4], name: "Far Trail"),
            ]
        )
        let points = [
            point(47.6302, 13.12652, at: 0),
            point(47.6307, 13.12652, at: 60),
            point(47.6312, 13.12652, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: graph)

        #expect(result.matchedTrailName == "Far Trail")
        #expect(RouteReviewSection.pointsMoved(result.points, from: points))
    }

    @Test("the nearest of many parallel trails wins the shortlist")
    func nearestOfManyParallelTrailsWins() {
        // The shortlist keeps only the closest few candidates, so an edge
        // offered twice would evict a genuine one. Eleven parallel trails
        // around the hiker is more than that shortlist holds.
        var nodes: [TrailGraphNode] = []
        var ways: [FixtureWay] = []
        for offset in -5...5 {
            let longitude = 12.8600 + Double(offset) * 0.0004
            let first = Int64(offset + 5) * 2 + 1
            nodes += TrailGraphNode.numbered(
                [47.6300, 47.6320].map { CLLocationCoordinate2D(latitude: $0, longitude: longitude) },
                from: first
            )
            ways.append(FixtureWay(id: Int64(offset + 5) + 10, through: [first, first + 1], name: "Trail \(offset)"))
        }
        let points = [
            point(47.6302, 12.86005, at: 0, accuracy: 30),
            point(47.6307, 12.86005, at: 60, accuracy: 30),
            point(47.6312, 12.86005, at: 120, accuracy: 30),
        ]

        let result = TrailMatcher.match(
            points: points,
            graph: TrailGraph(nodes: nodes, ways: ways)
        )

        #expect(result.matchedTrailName == "Trail 0")
        #expect(result.points.allSatisfy { point in
            point.longitude.isApproximatelyEqual(to: 12.8600, absoluteTolerance: 0.00001)
        })
    }
}
