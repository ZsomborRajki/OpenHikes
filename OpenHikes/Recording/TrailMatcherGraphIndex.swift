//
//  TrailMatcherGraphIndex.swift
//  OpenHikes
//
//  HMM candidate index used by TrailMatcher.
//
//  A transition with no measured distance never turns round on an edge
//  (``TrailMatcherGraphIndex/doublesBack(_:)``). A path through nodes can walk
//  on to a node and straight back over what it just walked, and the fixes'
//  scatter alone can make that the likelier length: a spur nobody walked. With
//  a pedometer's count the turn stays, because the hiker may have walked a
//  dead end and back.
//
//  A turn is told by the two nodes walked between, never by the edge, because
//  OpenStreetMap can draw one stretch twice, as two edges over the same two
//  nodes. Between two such edges every option can be a turn, and the
//  transition may offer nothing.
//
//  It is looked for to a tolerance of rounding and not of GPS: the signature
//  options are told apart by leaves out a stretch within a fix's accuracy, and
//  would hide a turn there.

import Algorithms
import CoreLocation
import Foundation
import HeapModule
import OrderedCollections

// MARK: - Shared types (used by TrailMatcher and TrailMatcherGraphIndex)

nonisolated struct TrailMatcherCandidate: Comparable {
    let edgeIndex: Int
    let projectedCoordinate: CLLocationCoordinate2D
    let offsetMeters: Double
    let offRouteMeters: Double

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.offRouteMeters == rhs.offRouteMeters
            ? lhs.edgeIndex < rhs.edgeIndex
            : lhs.offRouteMeters < rhs.offRouteMeters
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.offRouteMeters == rhs.offRouteMeters
            && lhs.edgeIndex == rhs.edgeIndex
    }
}

nonisolated struct TrailMatcherTransitionAlternative {
    let distanceMeters: Double
    let coordinates: [CLLocationCoordinate2D]
    let trailNames: [String]
}

nonisolated struct TrailMatcherTransition {
    let distanceMeters: Double
    let coordinates: [CLLocationCoordinate2D]
    let likelihoodMargin: Double
    let trailNames: [String]
    let alternatives: [TrailMatcherTransitionAlternative]
}

nonisolated struct TrailMatcherTransitionParameters {
    let expectedDistance: Double
    let maximumDistance: Double
    let beta: Double
    let isSparse: Bool
    let hasDistanceEvidence: Bool
    let startEndpointTolerance: Double
    let endEndpointTolerance: Double
}

// MARK: - Graph Index

nonisolated struct TrailMatcherGraphIndex {
    struct Adjacency {
        let nodeID: Int64
        let edgeIndex: Int
        let distance: Double
    }

    struct Traversal: Hashable {
        let edgeIndex: Int
        let isForward: Bool
    }

    struct PathOption {
        let distance: Double
        let coordinates: [CLLocationCoordinate2D]
        let signature: [Traversal]
        let trailNames: [String]
    }

    struct Endpoint {
        let nodeID: Int64
        let cost: Double
    }

    struct EdgeEndpoints {
        let start: CLLocationCoordinate2D
        let end: CLLocationCoordinate2D
    }

    /// Which of a graph's ways an index is built over, and what walking one
    /// costs. See ``TrailGraphHighway`` for why there are two.
    enum Network {
        /// Trails only, each metre costing a metre. What a recording is
        /// matched against and a breakdown measured over.
        case trails
        /// Trails and the roads joining them, roads costing more, so that a
        /// drawn leg takes a lane only to reach the next path.
        case walking
    }

    let nodes: [Int64: TrailGraphNode]
    let edges: [TrailGraphEdge]
    let edgeEndpoints: [EdgeEndpoints]
    /// What a metre of each edge costs a route, by edge index: `1` for every
    /// edge of a ``Network/trails`` index.
    let edgeWeights: [Double]
    let adjacency: [Int64: [Adjacency]]
    let grid: EdgeGrid
    var shortestPathCache: [NodePair: NodePath] = [:]

    init(graph: TrailGraph, network: Network = .trails) {
        let nodeMap = graph.nodes.keyed(by: \.id)
        var validEdges: [TrailGraphEdge] = []
        var endpoints: [EdgeEndpoints] = []
        validEdges.reserveCapacity(graph.edges.count)
        endpoints.reserveCapacity(graph.edges.count)
        for edge in graph.edges where network == .walking || edge.isTrail {
            guard let start = nodeMap[edge.fromNodeID]?.coordinate,
                  let end = nodeMap[edge.toNodeID]?.coordinate else { continue }
            validEdges.append(edge)
            endpoints.append(EdgeEndpoints(start: start, end: end))
        }
        // Only the nodes a kept edge touches, so that a trails index holds the
        // same whether or not its graph has roads in it.
        if network == .walking {
            nodes = nodeMap
        } else {
            let touched = Set(validEdges.flatMap { [$0.fromNodeID, $0.toNodeID] })
            nodes = nodeMap.filter { id, _ in touched.contains(id) }
        }
        // The graph's own array where every edge is kept, so that whoever
        // keeps the graph beside this index, as the hiking router does, holds
        // one array of edges and not two.
        edges = validEdges.count == graph.edges.count ? graph.edges : validEdges
        edgeEndpoints = endpoints
        edgeWeights = validEdges.map { edge in
            network == .walking ? TrailGraphHighway.walkingCost(of: edge.highway) : 1
        }
        grid = EdgeGrid(endpoints: endpoints)
        var adjacencyMap: [Int64: [Adjacency]] = [:]
        for (edgeIndex, edge) in validEdges.enumerated() {
            let cost = edge.lengthMeters * edgeWeights[edgeIndex]
            adjacencyMap[edge.fromNodeID, default: []].append(
                Adjacency(nodeID: edge.toNodeID, edgeIndex: edgeIndex, distance: cost)
            )
            adjacencyMap[edge.toNodeID, default: []].append(
                Adjacency(nodeID: edge.fromNodeID, edgeIndex: edgeIndex, distance: cost)
            )
        }
        adjacency = adjacencyMap
    }

    /// What crossing all of edge `index` costs a route: its length for a
    /// trails index, and more than that for a road in a walking one. The unit
    /// every ``NodePath/distance`` is in.
    func cost(ofEdge index: Int) -> Double {
        edges[index].lengthMeters * edgeWeights[index]
    }
}

// MARK: - Candidate lookup

nonisolated extension TrailMatcherGraphIndex {
    private static let candidateSearchRadiusMeters = 50.0
    private static let candidateSearchAccuracyFactor = 3.0

    func candidates(for point: RecordingPoint) -> [TrailMatcherCandidate] {
        let radius = max(
            Self.candidateSearchRadiusMeters,
            point.horizontalAccuracy * Self.candidateSearchAccuracyFactor
        )
        var closest = Heap<TrailMatcherCandidate>()
        forEachProjection(of: point.coordinate, within: radius) { candidate in
            closest.insert(candidate)
            if closest.count > TrailMatcher.maximumCandidatesPerFix {
                closest.removeMax()
            }
        }
        var result: [TrailMatcherCandidate] = []
        result.reserveCapacity(closest.count)
        while let next = closest.popMin() { result.append(next) }
        return result
    }
}

// MARK: - Transition lookup

nonisolated extension TrailMatcherGraphIndex {
    private static let similarityThresholdFraction = 0.15
    /// How short a stretch of the start's or the end's edge still counts as
    /// walked when looking for a turn: rounding, not GPS.
    private static let turnToleranceMeters = 1e-6

    mutating func transition(
        from start: TrailMatcherCandidate,
        to end: TrailMatcherCandidate,
        parameters: TrailMatcherTransitionParameters
    ) -> TrailMatcherTransition? {
        var options: [PathOption] = []
        let startEdge = edges[start.edgeIndex]
        let endEdge = edges[end.edgeIndex]
        if start.edgeIndex == end.edgeIndex {
            options.append(
                PathOption(
                    distance: abs(end.offsetMeters - start.offsetMeters),
                    coordinates: [start.projectedCoordinate, end.projectedCoordinate],
                    signature: [
                        Traversal(
                            edgeIndex: start.edgeIndex,
                            isForward: end.offsetMeters >= start.offsetMeters
                        ),
                    ],
                    trailNames: startEdge.displayName.map { [$0] } ?? []
                )
            )
        }
        options.append(contentsOf: collectNodePathOptions(
            from: start,
            to: end,
            startEdge: startEdge,
            endEdge: endEdge,
            parameters: parameters
        ))
        var unique: OrderedDictionary<[Traversal], PathOption> = [:]
        for option in options where option.distance <= parameters.maximumDistance {
            if let existing = unique[option.signature] {
                if option.distance < existing.distance {
                    unique[option.signature] = option
                }
            } else {
                unique[option.signature] = option
            }
        }
        let ranked = unique.values.sorted { lhs, rhs in
            let lhsError = abs(lhs.distance - parameters.expectedDistance)
            let rhsError = abs(rhs.distance - parameters.expectedDistance)
            if lhsError == rhsError { return lhs.distance < rhs.distance }
            return lhsError < rhsError
        }
        guard let best = ranked.first else { return nil }
        let margin = computeLikelihoodMargin(ranked: ranked, parameters: parameters)
        return makeTransitionResult(best: best, ranked: ranked, likelihoodMargin: margin, parameters: parameters)
    }

    private mutating func collectNodePathOptions(
        from start: TrailMatcherCandidate,
        to end: TrailMatcherCandidate,
        startEdge: TrailGraphEdge,
        endEdge: TrailGraphEdge,
        parameters: TrailMatcherTransitionParameters
    ) -> [PathOption] {
        let startEndpoints = endpoints(ofEdge: start.edgeIndex, atOffset: start.offsetMeters)
        let endEndpoints = endpoints(ofEdge: end.edgeIndex, atOffset: end.offsetMeters)
        let optionLimit = parameters.isSparse ? 5 : 1
        var options: [PathOption] = []
        for startEndpoint in startEndpoints {
            for endEndpoint in endEndpoints {
                let available = parameters.maximumDistance
                    - startEndpoint.cost - endEndpoint.cost
                guard available >= 0 else { continue }
                for path in pathOptions(
                    from: startEndpoint.nodeID,
                    to: endEndpoint.nodeID,
                    maximumDistance: available,
                    limit: optionLimit
                ) {
                    if !parameters.hasDistanceEvidence, doublesBack(pathSignature(
                        start: start,
                        startEndpoint: startEndpoint,
                        path: path,
                        end: end,
                        endEndpoint: endEndpoint,
                        tolerances: (Self.turnToleranceMeters, Self.turnToleranceMeters)
                    )) { continue }
                    var coordinates = [start.projectedCoordinate]
                    coordinates.append(
                        contentsOf: path.nodes.compactMap { nodes[$0]?.coordinate }
                    )
                    coordinates.append(end.projectedCoordinate)
                    let names = (
                        [startEdge.displayName]
                            + path.edgeIndices.map { edges[$0].displayName }
                            + [endEdge.displayName]
                    ).compactMap(\.self)
                    options.append(
                        PathOption(
                            distance: startEndpoint.cost + path.distance + endEndpoint.cost,
                            coordinates: TrailMatcher.deduplicated(coordinates),
                            signature: pathSignature(
                                start: start,
                                startEndpoint: startEndpoint,
                                path: path,
                                end: end,
                                endEndpoint: endEndpoint,
                                tolerances: (
                                    parameters.startEndpointTolerance,
                                    parameters.endEndpointTolerance
                                )
                            ),
                            trailNames: OrderedSet(names).elements
                        )
                    )
                }
            }
        }
        return options
    }

    private func computeLikelihoodMargin(
        ranked: [PathOption],
        parameters: TrailMatcherTransitionParameters
    ) -> Double {
        guard parameters.isSparse, ranked.count > 1,
              let best = ranked.first else { return .infinity }
        let bestError = abs(best.distance - parameters.expectedDistance)
        let nextError = abs(ranked[1].distance - parameters.expectedDistance)
        let similarlyLong = !parameters.hasDistanceEvidence
            && abs(ranked[1].distance - best.distance)
                <= max(ranked[1].distance, best.distance) * Self.similarityThresholdFraction
        return similarlyLong
            ? 0
            : max(0, (nextError - bestError) / parameters.beta)
    }

    private func makeTransitionResult(
        best: PathOption,
        ranked: [PathOption],
        likelihoodMargin: Double,
        parameters: TrailMatcherTransitionParameters
    ) -> TrailMatcherTransition {
        let alternatives: [TrailMatcherTransitionAlternative] = parameters.isSparse
            ? ranked.prefix(2).map { alt in
                TrailMatcherTransitionAlternative(
                    distanceMeters: alt.distance,
                    coordinates: alt.coordinates,
                    trailNames: alt.trailNames.sorted()
                )
            }
            : []
        return TrailMatcherTransition(
            distanceMeters: best.distance,
            coordinates: best.coordinates,
            likelihoodMargin: likelihoodMargin,
            trailNames: best.trailNames,
            alternatives: alternatives
        )
    }

    /// The edges an option walks, in order and each in its direction, leaving
    /// out a stretch of the start's or the end's edge no longer than that
    /// end's tolerance.
    ///
    /// Asked twice of each option: with each fix's accuracy, for the signature
    /// that tells options apart, and with rounding alone, for the turn that
    /// rules one out.
    func pathSignature(
        start: TrailMatcherCandidate,
        startEndpoint: Endpoint,
        path: NodePath,
        end: TrailMatcherCandidate,
        endEndpoint: Endpoint,
        tolerances: (start: Double, end: Double)
    ) -> [Traversal] {
        var traversals: [Traversal] = []
        traversals.reserveCapacity(path.edgeIndices.count + 2)
        if startEndpoint.cost > tolerances.start {
            traversals.append(
                Traversal(
                    edgeIndex: start.edgeIndex,
                    isForward: startEndpoint.nodeID == edges[start.edgeIndex].toNodeID
                )
            )
        }
        for (edgeIndex, node) in zip(path.edgeIndices, path.nodes) {
            traversals.append(
                Traversal(
                    edgeIndex: edgeIndex,
                    isForward: node == edges[edgeIndex].fromNodeID
                )
            )
        }
        if endEndpoint.cost > tolerances.end {
            traversals.append(
                Traversal(
                    edgeIndex: end.edgeIndex,
                    isForward: endEndpoint.nodeID == edges[end.edgeIndex].fromNodeID
                )
            )
        }
        return traversals
    }

    /// Whether `traversals` walks between two nodes and then straight back
    /// between them, along the same edge or another over the same two nodes.
    func doublesBack(_ traversals: [Traversal]) -> Bool {
        zip(traversals, traversals.dropFirst()).contains { walked, next in
            let (walkedFrom, walkedTo) = ends(of: walked)
            let (nextFrom, nextTo) = ends(of: next)
            return nextFrom == walkedTo && nextTo == walkedFrom
        }
    }

    /// The node `traversal` walks its edge from and the one it walks towards.
    private func ends(of traversal: Traversal) -> (from: Int64, towards: Int64) {
        let edge = edges[traversal.edgeIndex]
        return traversal.isForward ? (edge.fromNodeID, edge.toNodeID) : (edge.toNodeID, edge.fromNodeID)
    }
}
