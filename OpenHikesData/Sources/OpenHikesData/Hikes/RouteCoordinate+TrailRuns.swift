//
//  RouteCoordinate+TrailRuns.swift
//  OpenHikesData
//
//  A stored route cut at its pauses, as ``TrailRuns``. A ``RouteBoundary`` sits
//  on the point a pause *arrives* at, and a reader wants legs and runs. That
//  conversion is where a reader could be off by one, so it is made here alone.
//

import OpenHikesShared

nonisolated public extension [RouteCoordinate] {
    /// The route cut at its pauses: a paused leg is not distance and not
    /// trail (see ``RouteBoundary``).
    var trailRuns: TrailRuns {
        trailRuns(cutAt: \.isPauseBoundary)
    }

    /// The route cut at every leg arriving at a point `isCut` holds for: for a
    /// reader that refuses more than a pause. A photograph's place refuses the
    /// app's own bridges across a lost signal too (`RecordedRouteLegs`), where
    /// the profile projects onto them.
    func trailRuns(cutAt isCut: (RouteCoordinate) -> Bool) -> TrailRuns {
        TrailRuns(pointCount: count, pauseIndices: indices.filter { isCut(self[$0]) })
    }
}
