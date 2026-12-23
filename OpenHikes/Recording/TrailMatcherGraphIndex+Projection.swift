//
//  TrailMatcherGraphIndex+Projection.swift
//  OpenHikes
//
//  Where a coordinate lands on the edges of a trail graph near it, and what
//  leaving that spot through either end of its edge costs. Written once for
//  the recorder's candidates (``TrailMatcherGraphIndex/candidates(for:)``),
//  the trail maker's leg ends (`TrailLegRouter.swift`) and a breakdown
//  (``TrailBreakdownAnalyzer``), each of which picks among the answers by its
//  own rule.

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension TrailMatcherGraphIndex {
    /// A coordinate projected onto one edge: the edge, the nearest point on
    /// it, how far along it that point is from the edge's `fromNodeID`, and
    /// how far the coordinate is from it.
    typealias EdgeProjection = TrailMatcherCandidate

    /// Calls `body` with `coordinate`'s projection onto every edge within
    /// `radiusMeters` of it, in no particular order. Goes through the spatial
    /// grid, because a z12 tile of Alpine mapping is thousands of segments.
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
    /// it through, from-node first, and what reaching each costs: metres, or
    /// the edge's weighted metres when `weighted`. Neither cost is below zero,
    /// whatever the offset's rounding.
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
