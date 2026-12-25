//
//  TrailMatcherReversalTests.swift
//  OpenHikesTests
//
//  A transition that walks to the end of an edge and straight back along it.
//  `TrailMatcherGraphIndex.swift` says why one is refused, and how it is told.
//
//  The fixes here are a few metres short of a node and scattered 15 m apart
//  across the trail. Along the edge almost nothing is between them, so the turn
//  at the node is nearer the distance the matcher expects. None of these legs
//  has a pedometer's count. One that does may still turn at a dead end, which
//  ``TrailMatcherTests`` holds.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail matcher reversals")
struct TrailMatcherReversalTests {
    /// Metres of longitude in degrees at latitude 47.63, where one degree is
    /// 74 934 m.
    private static func east(_ meters: Double) -> Double { meters / 74_934 }
    /// Metres of latitude in degrees: one degree is 111 195 m.
    private static func north(_ meters: Double) -> Double { meters / 111_195 }

    private let point = FixtureFix(accuracy: 5, elevation: 600)

    /// One straight way east along latitude 47.63 through `longitudes`, a node
    /// at each, numbered from 1.
    private func straightWay(through longitudes: [Double]) -> TrailGraph {
        let nodes = TrailGraphNode.numbered(
            longitudes.map { CLLocationCoordinate2D(latitude: 47.63, longitude: $0) }
        )
        return TrailGraph(nodes: nodes, ways: [FixtureWay(id: 10, through: nodes.map(\.id), name: "Lake Path")])
    }

    /// Two edges of 149.87 m, the second ending in node 3 with nothing beyond.
    private func deadEndWay() -> TrailGraph {
        straightWay(through: [12.8600, 12.8620, 12.8640])
    }

    /// ``deadEndWay()`` with its second edge drawn twice: by a second way from
    /// node 2 to node 3, or, `backAlongTheWay`, by the same way going on from
    /// node 3 back to node 2.
    private func deadEndWayDrawnTwice(backAlongTheWay: Bool) -> TrailGraph {
        let way = deadEndWay()
        let lastEdge = way.edges[1]
        let twin = TrailGraphEdge(
            id: TrailGraphEdgeID(wayID: backAlongTheWay ? 10 : 11, segmentIndex: backAlongTheWay ? 2 : 0),
            fromNodeID: backAlongTheWay ? 3 : 2,
            toNodeID: backAlongTheWay ? 2 : 3,
            lengthMeters: lastEdge.lengthMeters,
            name: "Lake Path"
        )
        return TrailGraph(sorting: way.nodes, edges: way.edges + [twin])
    }

    /// A fix 8 m short of node 3 of ``deadEndWay()``, `side` times 7.5 m north
    /// of the trail, as accurate as `accuracy` says.
    private func fixShortOfTheEnd(side: Double, at offset: TimeInterval, accuracy: Double = 5) -> RecordingPoint {
        point(47.63 + side * Self.north(7.5), 12.8640 - Self.east(8), at: offset, accuracy: accuracy)
    }

    /// The fix's candidate on segment `segment` of way `way`.
    private func candidate(
        for fix: RecordingPoint,
        onSegment segment: Int,
        in index: TrailMatcherGraphIndex,
        ofWay way: Int64 = 10
    ) throws -> TrailMatcherCandidate {
        let id = TrailGraphEdgeID(wayID: way, segmentIndex: segment)
        let edge = try #require(index.edges.firstIndex { $0.id == id })
        return try #require(index.candidates(for: fix).first { $0.edgeIndex == edge })
    }

    private func distance(
        from coordinate: CLLocationCoordinate2D,
        toNode node: Int64,
        in index: TrailMatcherGraphIndex
    ) throws -> Double {
        RouteGeometry.distanceMeters(from: coordinate, to: try #require(index.nodes[node]?.coordinate))
    }

    // MARK: - On one edge

    /// The matcher expects 15 m. On to node 3 and back is 16 m, against the 0 m
    /// between the two projections.
    ///
    /// At 10 m accuracy the 8 m to the node is within each fix's accuracy, so
    /// the signature that tells options apart leaves the turn out, and only
    /// looking to rounding finds it.
    @Test(
        "two fixes short of an edge's end are joined along it, not past the end and back",
        arguments: [5.0, 10.0]
    )
    func fixesShortOfTheEndStayOnTheEdge(accuracy: Double) throws {
        var index = TrailMatcherGraphIndex(graph: deadEndWay())
        let northern = fixShortOfTheEnd(side: 1, at: 0, accuracy: accuracy)
        let southern = fixShortOfTheEnd(side: -1, at: 10, accuracy: accuracy)
        let from = try candidate(for: northern, onSegment: 1, in: index)
        let to = try candidate(for: southern, onSegment: 1, in: index)
        let parameters = TrailMatcher.transitionParameters(from: northern, to: southern, evidenceDistance: nil)
        #expect(parameters.expectedDistance.isApproximatelyEqual(to: 15, absoluteTolerance: 0.1))

        let scored = index.transition(from: from, to: to, parameters: parameters)
        let transition = try #require(scored)

        #expect(transition.path.distanceMeters < 0.1)
        #expect(transition.path.coordinates.count == 2)
        for coordinate in transition.path.coordinates {
            #expect(try distance(from: coordinate, toNode: 3, in: index) > 7.9)
        }
    }

    /// The same two fixes at the end of a walk up the way.
    @Test("a recording that stops short of an edge's end draws no spur to it")
    func recordingShortOfTheEndDrawsNoSpur() {
        let points = [
            point(47.63, 12.8605, at: 0),
            point(47.63, 12.8615, at: 30),
            point(47.63, 12.8625, at: 60),
            point(47.63, 12.8633, at: 90),
            fixShortOfTheEnd(side: 1, at: 110),
            fixShortOfTheEnd(side: -1, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: deadEndWay())

        #expect(result.matchedLegCount > 0)
        let furthest = result.points.map(\.longitude).max() ?? 0
        #expect(furthest < 12.8640 - Self.east(4))
    }

    // MARK: - Over a stretch drawn twice

    /// The first test's fixes, one on each drawing of the last edge. Every way
    /// between the two edges turns, at node 2 or node 3, so there is no walk to
    /// offer. The walk between the two spots is along either edge, on which
    /// both fixes have a candidate.
    @Test(
        "a transition never turns onto another edge over the same two nodes",
        arguments: [false, true]
    )
    func noTurnOntoTheSameStretchDrawnAgain(backAlongTheWay: Bool) throws {
        var index = TrailMatcherGraphIndex(graph: deadEndWayDrawnTwice(backAlongTheWay: backAlongTheWay))
        let northern = fixShortOfTheEnd(side: 1, at: 0)
        let southern = fixShortOfTheEnd(side: -1, at: 10)
        let from = try candidate(for: northern, onSegment: 1, in: index)
        let to = try candidate(
            for: southern,
            onSegment: backAlongTheWay ? 2 : 0,
            in: index,
            ofWay: backAlongTheWay ? 10 : 11
        )
        let along = try candidate(for: southern, onSegment: 1, in: index)
        let parameters = TrailMatcher.transitionParameters(from: northern, to: southern, evidenceDistance: nil)

        let across = index.transition(from: from, to: to, parameters: parameters)
        let scored = index.transition(from: from, to: along, parameters: parameters)

        #expect(across.map(\.path.distanceMeters) == nil)
        #expect(try #require(scored).path.distanceMeters < 0.1)
    }

    @Test(
        "a recording that stops short of a stretch drawn twice draws no spur to its end",
        arguments: [false, true]
    )
    func recordingShortOfAStretchDrawnTwiceDrawsNoSpur(backAlongTheWay: Bool) {
        let points = [
            point(47.63, 12.8605, at: 0),
            point(47.63, 12.8615, at: 30),
            point(47.63, 12.8625, at: 60),
            point(47.63, 12.8633, at: 90),
            fixShortOfTheEnd(side: 1, at: 110),
            fixShortOfTheEnd(side: -1, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: deadEndWayDrawnTwice(backAlongTheWay: backAlongTheWay))

        #expect(result.matchedLegCount > 0)
        let furthest = result.points.map(\.longitude).max() ?? 0
        #expect(furthest < 12.8640 - Self.east(4))
    }

    // MARK: - Through a node

    /// The second edge is 14 m long, from node 2 to node 3. One fix is 2 m short
    /// of node 2 on the first edge and the other 8 m short of node 3 on the
    /// second, so 8 m of trail is between them and the matcher expects 17 m. On
    /// to node 3 and back is 24 m, nearer 17 than 8 is.
    ///
    /// Westbound the turn is where the path leaves the start's edge, and
    /// eastbound where it joins the end's.
    @Test(
        "a path never doubles back along the edge it leaves or joins",
        arguments: [false, true]
    )
    func pathDoesNotDoubleBackAtEitherEnd(eastbound: Bool) throws {
        let nodeThree = 12.8620 + Self.east(14)
        var index = TrailMatcherGraphIndex(graph: straightWay(through: [12.8600, 12.8620, nodeThree, 12.8640]))
        let onTheFirst = point(47.63 + Self.north(7.5), 12.8620 - Self.east(2), at: eastbound ? 0 : 10)
        let onTheSecond = point(47.63 - Self.north(7.5), nodeThree - Self.east(8), at: eastbound ? 10 : 0)
        let (first, second) = eastbound ? (onTheFirst, onTheSecond) : (onTheSecond, onTheFirst)
        let from = try candidate(for: first, onSegment: eastbound ? 0 : 1, in: index)
        let to = try candidate(for: second, onSegment: eastbound ? 1 : 0, in: index)
        let parameters = TrailMatcher.transitionParameters(from: first, to: second, evidenceDistance: nil)
        #expect(parameters.expectedDistance.isApproximatelyEqual(to: 17, absoluteTolerance: 0.1))

        let scored = index.transition(from: from, to: to, parameters: parameters)
        let transition = try #require(scored)

        #expect(transition.path.distanceMeters.isApproximatelyEqual(to: 8, absoluteTolerance: 0.1))
        for coordinate in transition.path.coordinates {
            #expect(try distance(from: coordinate, toNode: 3, in: index) > 7.9)
        }
    }
}
