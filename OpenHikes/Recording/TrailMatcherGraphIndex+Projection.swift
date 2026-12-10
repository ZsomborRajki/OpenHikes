//
//  TrailMatcherGraphIndex+Projection.swift
//  OpenHikes
//
//  Where a coordinate lands on the edges of a trail graph near it, and what
//  leaving that spot through either end of its edge costs.
//
//  Three readers ask the first question, each choosing among the answers by a
//  rule of its own: the recorder keeps the nearest few as a fix's candidates
//  (``TrailMatcherGraphIndex/candidates(for:)``), the trail maker the nearest
//  one as a leg's end (`TrailLegRouter.swift`), and a breakdown the nearest with a
//  bias towards the way it was already on (``TrailBreakdownAnalyzer``). The
//  projection itself is written here once, so a fix to it reaches all three.
//  The two that route from the spot, the recorder and the maker, read the
//  endpoint costs from here too.
//

import CoreLocation
import Foundation
import OpenHikesData

nonisolated extension TrailMatcherGraphIndex {
    /// A coordinate projected onto one edge: the edge, the nearest point on
    /// it, how far along it that point is from the edge's `fromNodeID`, and
    /// how far the coordinate is from it. The matcher's candidates are these.
    typealias EdgeProjection = TrailMatcherCandidate

    /// Calls `body` with `coordinate`'s projection onto every edge within
    /// `radiusMeters` of it, in no particular order.
    ///
    /// Goes through the index's spatial grid rather than every edge: a z12
    /// tile of Alpine mapping is thousands of segments.
    func forEachProjection(
        of coordinate: CLLocationCoordinate2D,
        within radiusMeters: Double,
        _ body: (EdgeProjection) -> Void
    ) {
        grid.forEachEdge(near: coordinate, within: radiusMeters) { edgeIndex in
            let ends = edgeEndpoints[edgeIndex]
            let projection = RouteGeometry.project(
                coordinate,
                onSegmentFrom: ends.start,
                to: ends.end
            )
            guard projection.offRouteMeters <= radiusMeters else { return }
            body(
                EdgeProjection(
                    edgeIndex: edgeIndex,
                    projectedCoordinate: RouteGeometry.interpolate(
                        from: ends.start,
                        to: ends.end,
                        fraction: projection.fraction
                    ),
                    offsetMeters: edges[edgeIndex].lengthMeters * projection.fraction,
                    offRouteMeters: projection.offRouteMeters
                )
            )
        }
    }

    /// The two nodes a point `offsetMeters` along edge `edgeIndex` can leave
    /// it through, from-node first, and what reaching each costs.
    ///
    /// In metres unless `weighted`, when each metre costs what the edge's
    /// weight says, so a stretch of road costs what it would anywhere else on
    /// a route through a ``Network/walking`` index. Neither cost is below
    /// zero, whatever the offset's rounding.
    func endpoints(
        ofEdge edgeIndex: Int,
        atOffset offsetMeters: Double,
        weighted: Bool = false
    ) -> [Endpoint] {
        let edge = edges[edgeIndex]
        let weight = weighted ? edgeWeights[edgeIndex] : 1
        return [
            Endpoint(nodeID: edge.fromNodeID, cost: max(0, offsetMeters) * weight),
            Endpoint(nodeID: edge.toNodeID, cost: max(0, edge.lengthMeters - offsetMeters) * weight),
        ]
    }
}
