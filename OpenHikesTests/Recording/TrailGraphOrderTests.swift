//
//  TrailGraphOrderTests.swift
//  OpenHikesTests
//
//  The one order a trail graph keeps its nodes and edges in. `==` on two
//  graphs compares that order, and a region read from a square has to equal
//  the graph Overpass gives for it (*The trail graph* in `AGENTS.md`), so
//  every reader builds through `TrailGraph(sorting:edges:)`. These hold that
//  initializer to one answer whatever order it is handed.
//

import CoreLocation
@testable import OpenHikes
import Testing

@Suite("Trail graph order")
struct TrailGraphOrderTests {
    /// Ids that a sort by any one field alone would put out of order: two
    /// segments on each of two ways, the later way's with the lower indices
    /// listed first.
    static let nodes = [Int64(3), 1, 4, 2].map { id in
        TrailGraphNode(id: id, coordinate: CLLocationCoordinate2D(latitude: 46 + Double(id) / 1000, longitude: 7))
    }

    static let edges = [
        edge(way: 20, segment: 1, from: 3, to: 4),
        edge(way: 10, segment: 1, from: 2, to: 3),
        edge(way: 20, segment: 0, from: 2, to: 3),
        edge(way: 10, segment: 0, from: 1, to: 2),
    ]

    static func edge(way: Int64, segment: Int, from: Int64, to: Int64) -> TrailGraphEdge {
        TrailGraphEdge(
            id: TrailGraphEdgeID(wayID: way, segmentIndex: segment),
            fromNodeID: from,
            toNodeID: to,
            lengthMeters: 100
        )
    }

    @Test("edge ids order by way, then by segment")
    func edgeIDsOrderByWayThenSegment() {
        let ids = Self.edges.map(\.id).sorted()

        #expect(ids == [
            TrailGraphEdgeID(wayID: 10, segmentIndex: 0),
            TrailGraphEdgeID(wayID: 10, segmentIndex: 1),
            TrailGraphEdgeID(wayID: 20, segmentIndex: 0),
            TrailGraphEdgeID(wayID: 20, segmentIndex: 1),
        ])
    }

    @Test("a graph built from shuffled nodes and edges equals one built from them in order")
    func shuffledInputBuildsTheSameGraph() {
        let inOrder = TrailGraph(
            nodes: Self.nodes.sorted { $0.id < $1.id },
            edges: Self.edges.sorted { $0.id < $1.id }
        )
        let permutations: [([TrailGraphNode], [TrailGraphEdge])] = [
            (Self.nodes, Self.edges),
            (Self.nodes.reversed(), Self.edges.reversed()),
            (
                Array(Self.nodes.dropFirst(2) + Self.nodes.prefix(2)),
                Array(Self.edges.dropFirst() + Self.edges.prefix(1))
            ),
        ]

        for (shuffledNodes, shuffledEdges) in permutations {
            #expect(TrailGraph(sorting: shuffledNodes, edges: shuffledEdges) == inOrder)
        }
        #expect(inOrder.nodes.map(\.id) == [1, 2, 3, 4])
    }

    @Test("a merged graph is in the same order as one built from its parts")
    func mergingKeepsTheOrder() {
        let first = TrailGraph(sorting: Self.nodes.prefix(2), edges: Self.edges.prefix(2))
        let second = TrailGraph(sorting: Self.nodes.dropFirst(2), edges: Self.edges.dropFirst(2))

        #expect(second.merging(first) == TrailGraph(sorting: Self.nodes, edges: Self.edges))
    }
}
