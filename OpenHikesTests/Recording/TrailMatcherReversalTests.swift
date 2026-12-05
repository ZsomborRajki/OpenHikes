//
//  TrailMatcherReversalTests.swift
//  OpenHikesTests
//
//  A transition that walks to the end of an edge and straight back along it.
//
//  Two fixes a few metres short of a node, scattered either side of the trail,
//  project to nearly the same spot on its edge, so the walk between them along
//  the edge is nearly nothing. The router offered a second answer as well: on
//  to the node, the empty path from the node to itself, and back. That one is
//  twice the few metres long, and with the fixes 15 m apart sideways the
//  expected distance is nearer it than nothing, so it was drawn: a spur down
//  the trail and back that nobody walked. The same doubling back hid at either
//  end of a longer path, whose first edge went back along the one the start
//  was on, or whose last edge came back along the end's, and there the node it
//  turned at need be no more than the next point of the way.
//
//  OpenStreetMap can draw one stretch of trail twice: two ways over the same
//  two nodes, or one way out to a node and back over them. Each is an edge of
//  its own, so a walk on to the node along one and back along the other turned
//  round as surely as one that came back along the same edge.
//
//  None of these legs has a pedometer's count. One that does may still turn
//  at a dead end, which ``TrailMatcherTests`` holds ("pedometer evidence can
//  select a same-edge turnaround").
//
//  The fixes and the parameters are made the way a recording makes them,
//  through ``TrailMatcherGraphIndex/candidates(for:)`` and
//  ``TrailMatcher/transitionParameters(from:to:evidenceDistance:)``, so what is
//  under test is the answer a recording would get.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail matcher reversals")
struct TrailMatcherReversalTests {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    /// Metres of longitude in degrees at latitude 47.63, by the haversine
    /// radius ``RouteGeometry`` uses: one degree there is 74 934 m.
    private static func east(_ meters: Double) -> Double { meters / 74_934 }
    /// Metres of latitude in degrees: one degree is 111 195 m.
    private static func north(_ meters: Double) -> Double { meters / 111_195 }

    private func point(
        _ latitude: Double,
        _ longitude: Double,
        at offset: TimeInterval,
        accuracy: Double = 5
    ) -> RecordingPoint {
        RecordingPoint(
            latitude: latitude,
            longitude: longitude,
            timestamp: start.addingTimeInterval(offset),
            horizontalAccuracy: accuracy,
            elevation: 600
        )
    }

    /// One straight way east along latitude 47.63 through `longitudes`, a node
    /// at each, numbered from 1.
    private func straightWay(through longitudes: [Double]) -> TrailGraph {
        let nodes = longitudes.enumerated().map { offset, longitude in
            TrailGraphNode(
                id: Int64(offset + 1),
                coordinate: CLLocationCoordinate2D(latitude: 47.63, longitude: longitude)
            )
        }
        let edges = zip(nodes, nodes.dropFirst()).enumerated().map { segment, pair in
            TrailGraphEdge(
                id: TrailGraphEdgeID(wayID: 10, segmentIndex: segment),
                fromNodeID: pair.0.id,
                toNodeID: pair.1.id,
                lengthMeters: RouteGeometry.distanceMeters(
                    from: pair.0.coordinate,
                    to: pair.1.coordinate
                ),
                name: "Lake Path",
                hikingRouteName: nil,
                sacScale: nil,
                trailVisibility: nil,
                access: nil,
                surface: nil
            )
        }
        return TrailGraph(nodes: nodes, edges: edges)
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

    /// The fixes are 15 m apart, so 15 m is what the matcher expects, and on
    /// to node 3 and back is 16 m against the 0 m between the two
    /// projections. Only the walk along the edge is a walk; the other turns
    /// round where nobody turned.
    ///
    /// At 10 m accuracy the 8 m to the node is within each fix's accuracy, so
    /// the signature that tells options apart leaves out both stretches of
    /// the turn, and the turn is found only by looking to rounding.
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

        #expect(transition.distanceMeters < 0.1)
        #expect(transition.coordinates.count == 2)
        for coordinate in transition.coordinates {
            #expect(try distance(from: coordinate, toNode: 3, in: index) > 7.9)
        }
    }

    /// The same two fixes end to end, behind a walk up the way, so the spur
    /// would be on the saved line: nothing drawn may reach node 3.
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

    /// The fixes of the first test, one on each drawing of the last edge: on
    /// to node 3 along one and back along the other is the same 16 m turn,
    /// and every other way between the two edges turns as well, at node 2 or
    /// node 3, so there is no walk to offer. The walk between the two spots
    /// is the one along either edge, on which both fixes have a candidate.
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

        #expect(across.map(\.distanceMeters) == nil)
        #expect(try #require(scored).distanceMeters < 0.1)
    }

    /// The recording of the second test over the stretch drawn twice: nothing
    /// drawn may reach node 3 whichever drawing each fix is put on.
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

    /// A way whose second edge is 14 m, from node 2 to node 3, between two of
    /// 149.87 m and 135.87 m: a point of the way like any other.
    ///
    /// One fix is 2 m short of node 2 on the first edge and the other 8 m
    /// short of node 3 on the second, 15 m apart sideways, so 8 m of trail is
    /// between them and the matcher expects 17 m. On to node 3 and back along
    /// the second edge is 24 m, nearer 17 than 8 is, at whichever end of the
    /// path it turns: where it leaves the start's edge, walking west, or where
    /// it joins the end's, walking east.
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

        #expect(transition.distanceMeters.isApproximatelyEqual(to: 8, absoluteTolerance: 0.1))
        for coordinate in transition.coordinates {
            #expect(try distance(from: coordinate, toNode: 3, in: index) > 7.9)
        }
    }
}
