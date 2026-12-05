//
//  TrailMatcherGraphIndex.swift
//  OpenHikes
//
//  HMM candidate index used by TrailMatcher.
//
//  A transition with no measured distance never turns round on an edge. A
//  path through nodes leaves the start's edge through either of its nodes and
//  joins the end's through either of its, and every pairing is routed, so one
//  pairing can walk on to a node and straight back over what it just walked:
//  from a candidate a few metres short of a node, on to it, the empty path
//  from the node to itself, and back to a candidate beside the first. Its
//  signature is not the walk along the edge's, so both were ranked, and when
//  two fixes scattered either side of the trail put the expected distance
//  nearer twice those few metres than nothing, the turn won and the saved line
//  had a spur nobody walked. A path's first edge could do the same to the
//  start's edge, and its last edge to the end's.
//
//  Without distance evidence the expected distance is the straight line
//  between the two fixes, and a walk that turns back ends nearer where it
//  began, so that line favours a turn only through the fixes' scatter. Such an
//  option is dropped there (``doublesBack(_:)``). A pedometer's count is
//  another matter: it can say the hiker walked to the end of a dead end and
//  back between two fixes, and then the turn is the answer, so a leg with one
//  keeps its turns. Beside each turn stands an option shorter by twice the
//  stretch turned on (the walk along the edge, or the pairing through the
//  edge's other node), so the shortest option is never one, and no transition
//  loses its answer by the rule but the one below.
//
//  A turn is told by the two nodes walked between, never by the edge.
//  OpenStreetMap can draw one stretch twice, as two ways over the same two
//  nodes or as one way out to a node and back over them, and each drawing is
//  an edge of its own, so on to the node along one and back along the other is
//  the same spur. Between two such edges every option turns, unless it goes
//  round a loop, and the transition may offer nothing; the walk between the
//  two spots is the one along either edge, onto which both fixes project. The
//  signature still tells options apart by edge.
//
//  The turn is looked for over every metre walked, to a tolerance of rounding
//  rather than of GPS. The signature options are told apart by leaves out a
//  stretch of the start's or the end's edge within its fix's accuracy, so a
//  fix 8 m short of the node with 10 m accuracy would hide the turn there.
//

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
        /// Trails and the roads joining them, roads costing more — so a
        /// drawn leg takes a path wherever one goes and a lane only to
        /// reach the next.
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
        // Only the nodes a kept edge touches, so a trails index built from a
        // graph with roads in it holds what one built from a trails-only
        // graph always did.
        if network == .walking {
            nodes = nodeMap
        } else {
            let touched = Set(validEdges.flatMap { [$0.fromNodeID, $0.toNodeID] })
            nodes = nodeMap.filter { id, _ in touched.contains(id) }
        }
        // Every edge kept — every edge of a graph the decoders made, whose
        // edges always have both their nodes — is the graph's own array, in
        // its own order, so it is shared rather than copied: whoever keeps
        // the graph beside this index, as the hiking router does to know when
        // to reuse it, then keeps one array of edges and not two.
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
    /// walked when looking for a turn: rounding, not GPS (see the header).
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
    /// rules one out (see the header).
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
    /// between them, along the same edge or another over the same two nodes,
    /// which the header argues no option may without distance evidence.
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
