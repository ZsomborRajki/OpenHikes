//
//  RecordedRouteLegs.swift
//  OpenHikes
//
//  Whether a place is on the line a route actually measured, for a camera
//  whose own position is all there is to go on.
//
//  Tested against the legs and not the points alone: a GPX file can carry a fix
//  every twenty minutes, and a photograph taken on the trail between two of
//  them is far from both.
//
//  Only the legs that were walked and measured count. One arriving at a
//  ``RouteBoundary/paused`` point is a cable car or a drive, and one arriving
//  at a ``RouteProvenance/inferred`` point is the app's own guess across a lost
//  signal: neither may make a picture one of this walk. Their ends are real
//  fixes, and still count as points on the route. ``RouteProfile`` projects
//  onto a bridge, and has no answer for a route whose every leg is paused.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct RecordedRouteLegs: Sendable {
    /// Untimestamped ones included: a leg runs between neighbors whatever their
    /// clocks say.
    private let coordinates: [CLLocationCoordinate2D]
    /// A piece of one point is a fix with nothing measured beside it.
    private let runs: TrailRuns

    init(route: [RouteCoordinate]) {
        coordinates = route.map(\.clCoordinate)
        runs = route.trailRuns(cutAt: { $0.isPauseBoundary || $0.isInferred })
    }

    /// The closest point on a measured leg, or at any of the route's own
    /// points, and how far away it is. `nil` for an empty route.
    func nearestPoint(
        to coordinate: CLLocationCoordinate2D
    ) -> (coordinate: CLLocationCoordinate2D, meters: Double)? {
        var best: (coordinate: CLLocationCoordinate2D, meters: Double)?
        // In route order, so a tie goes to the earlier one.
        for piece in runs.pieces {
            // Every other point is an end of a measured leg, and is tested with
            // it.
            guard piece.count > 1 else {
                let point = coordinates[piece.lowerBound]
                let meters = RouteGeometry.distanceMeters(from: coordinate, to: point)
                if meters < (best?.meters ?? .infinity) {
                    best = (point, meters)
                }
                continue
            }
            for (start, end) in coordinates[piece].adjacentPairs() {
                let projection = RouteGeometry.project(coordinate, onSegmentFrom: start, to: end)
                if projection.offRouteMeters < (best?.meters ?? .infinity) {
                    best = (
                        RouteGeometry.interpolate(from: start, to: end, fraction: projection.fraction),
                        projection.offRouteMeters
                    )
                }
            }
        }
        return best
    }
}
