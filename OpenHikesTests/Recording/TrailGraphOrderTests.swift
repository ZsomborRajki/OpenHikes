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

    /// Three graphs that share a node and an edge, each with its own copy of
    /// them, as two regions do along their edge: merged at once, they are the
    /// graphs merged one at a time, the last one's copy kept.
    @Test("merging several graphs at once keeps what merging them one at a time keeps")
    func mergingSeveralAtOnceIsMergingThemInTurn() throws {
        let shared = (node: Int64(2), edge: TrailGraphEdgeID(wayID: 10, segmentIndex: 1))
        let ownNodes = Self.nodes.filter { $0.id != shared.node }
        let ownEdges = Self.edges.filter { $0.id != shared.edge }
        let graphs = ownNodes.indices.map { index in
            let copy = Double(index + 1)
            return TrailGraph(
                sorting: [
                    TrailGraphNode(id: shared.node, coordinate: CLLocationCoordinate2D(latitude: 46, longitude: copy)),
                    ownNodes[index],
                ],
                edges: [
                    TrailGraphEdge(id: shared.edge, fromNodeID: 2, toNodeID: 3, lengthMeters: copy),
                    ownEdges[index],
                ]
            )
        }
        let last = try #require(graphs.last)
        let inTurn = graphs.dropFirst().reduce(graphs[0]) { $0.merging($1) }

        let merged = TrailGraph(merging: graphs)

        #expect(merged == inTurn)
        #expect(merged.nodes.map(\.id) == [1, 2, 3, 4], "each node once, in order")
        #expect(merged.edges.count == Self.edges.count, "each edge once")
        #expect(
            merged.nodes.first { $0.id == shared.node } == last.nodes.first { $0.id == shared.node },
            "the last graph's copy of the shared node"
        )
        #expect(
            merged.edges.first { $0.id == shared.edge } == last.edges.first { $0.id == shared.edge },
            "the last graph's copy of the shared edge"
        )
        #expect(TrailGraph(merging: []) == .empty)
    }
}
