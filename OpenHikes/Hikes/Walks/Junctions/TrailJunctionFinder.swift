//
//  TrailJunctionFinder.swift
//  OpenHikes
//
//  Where a trail meets another, read off the trail graph along the line a
//  hiker is following, and what to do at each to stay on it.
//
//  - A junction is a node three or more *trails* leave. The graph holds the
//    roads that join trails too, and they are left out.
//  - It is on the line only where the line passes near it, arrives along one
//    of its ways and leaves along another. A line that does not follow the
//    ways says nothing there, because nothing said could be trusted.
//  - Straight on says nothing where every other way leaves at a wide angle.
//    Each junction is worked out for both directions of travel.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum TrailJunctionFinder {
    /// How close the line must pass a node for the node to be on it: a
    /// recording's spread either side of the path, and narrower than the gap
    /// between two paths side by side.
    static let nodeReachMeters: Double = 15
    /// How far out a way's direction and the line's are read: past the first
    /// few meters a junction is often mapped bent in, and still at this
    /// junction.
    static let armMeters: Double = 25
    /// A way that ends sooner than this at a dead end is a mapping stub, not
    /// a choice.
    static let minimumArmMeters: Double = 4
    static let wayAgreementDegrees: Double = 45
    static let straightDegrees: Double = 30
    /// How far from straight on every other way has to leave for straight on to
    /// need no word.
    static let competingDegrees: Double = 60
    /// Ways within this of straight on go on ahead, and two of them are a fork.
    static let aheadDegrees: Double = 75
    static let sharpDegrees: Double = 120
    /// Hits on one node closer than this along the line are one pass of it.
    static let passMergeMeters: Double = 30
    /// Most junctions one line is given. A day's trail meets far fewer: this
    /// bounds a corrupt line.
    static let junctionBudget = 500

    static let junctionDegree = 3
    /// The grid the junction nodes are filed in, in degrees: about 50 meters of
    /// latitude.
    private static let cellDegrees: Double = 0.0005
    /// Most cells one leg may search. A leg that would search more is a
    /// straight line across a gap, and no junction is announced along it.
    private static let maximumCellsPerLeg = 4096
    /// A floor on the longitude scale, so a leg beside a pole searches a
    /// bounded number of cells.
    private static let minimumLongitudeScale = 0.01

    /// The junctions along `profile`. Throws when the graph could not be had,
    /// which is not a line without junctions and is worth asking again.
    @concurrent
    static func junctions(
        along profile: RouteProfile,
        from provider: (any TrailGraphProviding)?
    ) async throws -> [TrailJunction] {
        try await find(along: profile, from: provider).junctions
    }

    struct Found: Sendable {
        let junctions: [TrailJunction]
        /// Whether the graph lacked ground the line crosses. A junction there
        /// is missing from ``junctions``, not absent from the trail.
        let isPartial: Bool
        /// Whether some of that ground is a region the network coming back can
        /// fill. A region past the network's budget only a download can.
        let awaitsNetwork: Bool
    }

    /// ``junctions(along:from:)`` for a caller that reads the line again when
    /// the rest could be had (``JunctionGuide``).
    ///
    /// - Parameter earlier: what an earlier read of the same line found. Those
    ///   not found again are kept where they stand on ground this read could
    ///   not reach, because an evicted region says nothing about the fork.
    @concurrent
    static func find(
        along profile: RouteProfile,
        from provider: (any TrailGraphProviding)?,
        keeping earlier: [TrailJunction] = []
    ) async throws -> Found {
        guard let provider, profile.coordinates.count > 1 else {
            return Found(junctions: [], isPartial: false, awaitsNetwork: false)
        }
        let assembled = try await provider.assembledGraph(covering: corridor(along: profile, for: provider))
        let found = try assembled.graphUnlessNothingCouldBeRead().map { junctions(along: profile, in: $0) } ?? []
        let kept = earlier.filter { junction in
            !found.contains { abs($0.distanceMeters - junction.distanceMeters) <= JunctionAnnouncer.sameJunctionMeters }
                && !ground(of: junction, along: profile, in: provider).isDisjoint(with: assembled.missingRegions)
        }
        let merged = (found + kept).sorted { $0.distanceMeters < $1.distanceMeters }
        return Found(
            junctions: Array(merged.prefix(junctionBudget)),
            isPartial: assembled.isPartial,
            awaitsNetwork: assembled.failure != nil
        )
    }

    /// How far along `profile`'s line each junction it passes is, whether or
    /// not there is anything to say there: a stretch pulled onto another path
    /// is bounded by them (``RouteReroute``).
    @concurrent
    static func passDistances(
        along profile: RouteProfile,
        from provider: (any TrailGraphProviding)?
    ) async throws -> [Double] {
        guard let provider, profile.coordinates.count > 1 else { return [] }
        let graph = try await provider.graph(covering: corridor(along: profile, for: provider))
        guard let graph, !graph.isEmpty else { return [] }
        let network = Network(graph)
        guard !network.junctionNodes.isEmpty else { return [] }
        return passes(along: profile, of: network).map(\.distanceMeters)
    }

    /// Every junction along `profile`'s line that something should be said
    /// about, ordered by distance.
    static func junctions(along profile: RouteProfile, in graph: TrailGraph) -> [TrailJunction] {
        let line = profile.coordinates
        guard line.count > 1, !graph.isEmpty else { return [] }
        let network = Network(graph)
        guard !network.junctionNodes.isEmpty else { return [] }
        let passes = Self.passes(along: profile, of: network)
        var result: [TrailJunction] = []
        for pass in passes {
            guard let junction = junction(at: pass, along: profile, in: network) else { continue }
            result.append(junction)
            if result.count == junctionBudget { break }
        }
        return result
    }

    // MARK: Passes

    struct Pass {
        let nodeID: Int64
        let distanceMeters: Double
    }

    static func passes(along profile: RouteProfile, of network: Network) -> [Pass] {
        let line = profile.coordinates
        let distances = profile.distances
        var hits: [Int64: [(along: Double, offset: Double)]] = [:]
        for index in line.indices.dropLast() {
            let length = distances[index + 1] - distances[index]
            // A paused leg has no length on the line, and was not walked.
            guard length > 0 else { continue }
            let start = line[index]
            let end = line[index + 1]
            for nodeID in network.junctionNodes(near: start, end, within: nodeReachMeters) {
                guard let node = network.nodes[nodeID] else { continue }
                let projection = RouteGeometry.project(node.coordinate, onSegmentFrom: start, to: end)
                guard projection.offRouteMeters <= nodeReachMeters else { continue }
                hits[nodeID, default: []].append(
                    (distances[index] + projection.fraction * length, projection.offRouteMeters)
                )
            }
        }
        var passes: [Pass] = []
        for (nodeID, nodeHits) in hits {
            var closest: (along: Double, offset: Double)?
            var lastAlong = -Double.infinity
            for hit in nodeHits.sorted(by: { $0.along < $1.along }) {
                if hit.along - lastAlong > passMergeMeters, let finished = closest {
                    passes.append(Pass(nodeID: nodeID, distanceMeters: finished.along))
                    closest = nil
                }
                if closest.map({ hit.offset < $0.offset }) ?? true { closest = hit }
                lastAlong = hit.along
            }
            if let closest { passes.append(Pass(nodeID: nodeID, distanceMeters: closest.along)) }
        }
        return passes.sorted { $0.distanceMeters < $1.distanceMeters }
    }

    // MARK: One junction

    /// What to say at `pass` walking either way, or `nil` when the line does
    /// not follow the ways there or there is nothing to say.
    static func junction(at pass: Pass, along profile: RouteProfile, in network: Network) -> TrailJunction? {
        let along = pass.distanceMeters
        guard along >= armMeters, along <= profile.totalDistanceMeters - armMeters,
              !profile.pauseDistances.contains(where: { abs($0 - along) < armMeters }),
              let before = profile.coordinate(atDistance: along - armMeters),
              let after = profile.coordinate(atDistance: along + armMeters),
              let node = network.nodes[pass.nodeID]
        else { return nil }
        // From the node, not from the line's closest point to it: a recording
        // passes a few meters to one side, and between two arms close together
        // its way on would point at the wrong one.
        let lineIn = RouteGeometry.bearing(from: before, to: node.coordinate)
        let lineOut = RouteGeometry.bearing(from: node.coordinate, to: after)
        let ways = network.wayBearings(from: node, armMeters: armMeters, minimumMeters: minimumArmMeters)
        guard let arrival = closest(ways, to: lineIn + 180),
              let exit = closest(ways, to: lineOut),
              arrival != exit
        else { return nil }
        let others = ways.indices.filter { $0 != arrival && $0 != exit }.map { ways[$0] }
        guard !others.isEmpty else { return nil }
        let towardsEnd = maneuver(heading: lineIn, exit: ways[exit], others: others)
        let towardsStart = maneuver(heading: lineOut + 180, exit: ways[arrival], others: others)
        guard towardsEnd != nil || towardsStart != nil else { return nil }
        return TrailJunction(distanceMeters: along, towardsEnd: towardsEnd, towardsStart: towardsStart)
    }

    private static func closest(_ ways: [Double], to wanted: Double) -> Int? {
        let difference = { (index: Int) in RouteGeometry.bearingDifference(ways[index], wanted) }
        guard let index = ways.indices.min(by: { difference($0) < difference($1) }),
              difference(index) <= wayAgreementDegrees
        else { return nil }
        return index
    }

    /// What a hiker arriving on `heading` does to leave by `exit`, or `nil`
    /// when going straight on is obvious.
    static func maneuver(heading: Double, exit: Double, others: [Double]) -> JunctionManeuver? {
        let turn = relative(exit, to: heading)
        let alternatives = others.map { relative($0, to: heading) }
        if abs(turn) <= straightDegrees, alternatives.allSatisfy({ abs($0) >= competingDegrees }) {
            return nil
        }
        let ahead = ([turn] + alternatives).filter { abs($0) <= aheadDegrees }
        if abs(turn) <= aheadDegrees, ahead.count > 1 {
            if turn <= (ahead.min() ?? turn) { return .keepLeft }
            if turn >= (ahead.max() ?? turn) { return .keepRight }
            return .straight
        }
        if abs(turn) <= straightDegrees { return .straight }
        if abs(turn) <= sharpDegrees { return turn < 0 ? .turnLeft : .turnRight }
        return turn < 0 ? .sharpLeft : .sharpRight
    }

    /// `bearing` as seen facing `heading`: negative to the left, positive to
    /// the right, in `-180..<180`.
    static func relative(_ bearing: Double, to heading: Double) -> Double {
        let delta = (bearing - heading).truncatingRemainder(dividingBy: 360)
        return delta < -180 ? delta + 360 : delta >= 180 ? delta - 360 : delta
    }

    // MARK: The network

    struct Network {
        let nodes: [Int64: TrailGraphNode]
        /// Each node's neighbors along a trail, once each.
        let neighbors: [Int64: [Int64]]
        let junctionNodes: Set<Int64>
        private let cells: [Cell: [Int64]]

        private struct Cell: Hashable {
            let row: Int
            let column: Int
        }

        init(_ graph: TrailGraph) {
            nodes = graph.nodes.keyed(by: \.id)
            var joined: [Int64: Set<Int64>] = [:]
            for edge in graph.edges where edge.isTrail && edge.fromNodeID != edge.toNodeID {
                joined[edge.fromNodeID, default: []].insert(edge.toNodeID)
                joined[edge.toNodeID, default: []].insert(edge.fromNodeID)
            }
            neighbors = joined.mapValues { $0.sorted() }
            let junctionIDs = Set(joined.filter { $0.value.count >= TrailJunctionFinder.junctionDegree }.keys)
            junctionNodes = junctionIDs
            var filed: [Cell: [Int64]] = [:]
            for nodeID in junctionIDs {
                guard let node = nodes[nodeID] else { continue }
                // Wrapped too, so a node at 180° itself is filed where a search
                // across the date line looks.
                let cell = Self.cell(of: node.coordinate)
                filed[Cell(row: cell.row, column: Self.wrapped(cell.column)), default: []].append(nodeID)
            }
            cells = filed
        }

        private static func cell(of coordinate: CLLocationCoordinate2D) -> Cell {
            Cell(
                row: Int((coordinate.latitude / TrailJunctionFinder.cellDegrees).rounded(.down)),
                column: Int((coordinate.longitude / TrailJunctionFinder.cellDegrees).rounded(.down))
            )
        }

        private static let columnsAround = Int((360 / TrailJunctionFinder.cellDegrees).rounded())

        /// `column` as the one a node's own longitude, in `-180..<180`, is
        /// filed under.
        private static func wrapped(_ column: Int) -> Int {
            let half = columnsAround / 2
            return ((column + half) % columnsAround + columnsAround) % columnsAround - half
        }

        /// The junction nodes in the cells a leg, widened by `reach` meters,
        /// overlaps.
        func junctionNodes(
            near start: CLLocationCoordinate2D,
            _ end: CLLocationCoordinate2D,
            within reach: Double
        ) -> [Int64] {
            guard let (low, high) = Self.searchedCells(start, end, within: reach) else { return [] }
            var found: [Int64] = []
            for row in low.row...high.row {
                for column in low.column...high.column {
                    found.append(contentsOf: cells[Cell(row: row, column: Self.wrapped(column))] ?? [])
                }
            }
            return found
        }

        /// Whether ``junctionNodes(near:_:within:)`` searches this leg at all.
        static func searches(
            _ start: CLLocationCoordinate2D,
            _ end: CLLocationCoordinate2D,
            within reach: Double
        ) -> Bool {
            searchedCells(start, end, within: reach) != nil
        }

        /// The lowest and highest cells a leg, widened by `reach` meters,
        /// overlaps, or `nil` for a leg too long to search.
        private static func searchedCells(
            _ start: CLLocationCoordinate2D,
            _ end: CLLocationCoordinate2D,
            within reach: Double
        ) -> (low: Cell, high: Cell)? {
            let latitudeReach = reach / RouteGeometry.metersPerDegreeLatitude
            let longitudeReach = reach / max(
                RouteGeometry.metersPerDegreeLongitude(atLatitude: start.latitude),
                TrailJunctionFinder.minimumLongitudeScale * RouteGeometry.metersPerDegreeLatitude
            )
            // The short way round, as the line measures it: a leg across the
            // antimeridian is a few meters of ground. Its columns run past
            // ±180° and are wrapped back.
            let span = RouteGeometry.normalizedLongitudeDelta(end.longitude - start.longitude)
            let low = Self.cell(of: CLLocationCoordinate2D(
                latitude: min(start.latitude, end.latitude) - latitudeReach,
                longitude: start.longitude + min(span, 0) - longitudeReach
            ))
            let high = Self.cell(of: CLLocationCoordinate2D(
                latitude: max(start.latitude, end.latitude) + latitudeReach,
                longitude: start.longitude + max(span, 0) + longitudeReach
            ))
            let rows = high.row - low.row + 1
            let columns = high.column - low.column + 1
            guard rows * columns <= TrailJunctionFinder.maximumCellsPerLeg else { return nil }
            return (low, high)
        }

        /// The bearing of each trail leaving `node`, leaving out a dead end
        /// shorter than `minimumMeters`.
        ///
        /// Read at `armMeters` itself, part of the way along an edge, as the
        /// line's own direction is. Read at the far end of a long edge, it can
        /// point where the line 25 meters out does not, and the junction would
        /// be dropped.
        func wayBearings(from node: TrailGraphNode, armMeters: Double, minimumMeters: Double) -> [Double] {
            (neighbors[node.id] ?? []).compactMap { first in
                var previous = node
                guard var current = nodes[first] else { return nil }
                var walked = 0.0
                var edge = RouteGeometry.distanceMeters(from: previous.coordinate, to: current.coordinate)
                while walked + edge < armMeters,
                      let onward = neighbors[current.id], onward.count == 2,
                      let nextID = onward.first(where: { $0 != previous.id }),
                      nextID != node.id,
                      let next = nodes[nextID] {
                    walked += edge
                    edge = RouteGeometry.distanceMeters(from: current.coordinate, to: next.coordinate)
                    previous = current
                    current = next
                }
                let length = walked + edge
                let isDeadEnd = (neighbors[current.id]?.count ?? 0) <= 1
                guard length >= minimumMeters || !isDeadEnd else { return nil }
                let end = length > armMeters
                    ? RouteGeometry.interpolate(
                        from: previous.coordinate,
                        to: current.coordinate,
                        fraction: (armMeters - walked) / edge
                    )
                    : current.coordinate
                return RouteGeometry.bearing(from: node.coordinate, to: end)
            }
        }
    }
}

// MARK: - The ground a junction was read from

nonisolated extension TrailJunctionFinder {
    /// The regions a junction was read from. The square is far smaller than a
    /// region, so its corners name every region it overlaps, once each is
    /// brought back across the antimeridian.
    private static func ground(
        of junction: TrailJunction,
        along profile: RouteProfile,
        in provider: any TrailGraphProviding
    ) -> Set<TrailGraphRegion> {
        guard let center = profile.coordinate(atDistance: junction.distanceMeters) else { return [] }
        let reach = nodeReachMeters + armMeters
        let latitudeReach = reach / RouteGeometry.metersPerDegreeLatitude
        let longitudeReach = reach / max(
            RouteGeometry.metersPerDegreeLongitude(atLatitude: center.latitude),
            minimumLongitudeScale * RouteGeometry.metersPerDegreeLatitude
        )
        let corners = [(-1.0, -1.0), (-1, 1), (1, -1), (1, 1)].map { north, east in
            CLLocationCoordinate2D(
                latitude: center.latitude + north * latitudeReach,
                longitude: RouteGeometry.normalizedLongitude(center.longitude + east * longitudeReach)
            )
        }
        return Set(corners.compactMap(provider.region(containing:)))
    }
}
