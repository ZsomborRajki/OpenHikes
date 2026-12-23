//
//  RouteInference.swift
//  OpenHikesData
//
//  Which parts of a saved route were reasoned about, and which the hiker chose
//  not to record. A recording that loses its fixes is still one line, so ground
//  nobody observed is drawn along a mapped trail or straight across. The map
//  draws those stretches apart from the measured ones.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared

nonisolated public extension [RouteCoordinate] {
    /// The stretches drawn across ground the recording never observed.
    ///
    /// ``RouteProvenance`` marks the segment *arriving* at a point, so each
    /// run begins at the point before it, or it would be drawn a segment away
    /// from the rest of the route.
    var inferredSegments: [[CLLocationCoordinate2D]] {
        var segments: [[CLLocationCoordinate2D]] = []
        var current: [CLLocationCoordinate2D] = []
        for (previous, point) in adjacentPairs() {
            guard point.isInferred else {
                if current.count > 1 { segments.append(current) }
                current = []
                continue
            }
            if current.isEmpty {
                current.append(previous.clCoordinate)
            }
            current.append(point.clCoordinate)
        }
        if current.count > 1 { segments.append(current) }
        return segments
    }

    /// The stretches the recording was paused across, one per paused leg
    /// (``TrailRuns/pausedLegs``), from the last fix before the pause to the
    /// first after it.
    ///
    /// Apart from ``inferredSegments``: "nobody was asked to watch this" is
    /// not "nobody watched this", and a route can carry both. See
    /// ``RouteBoundary``.
    var pausedSegments: [[CLLocationCoordinate2D]] {
        trailRuns.pausedLegs.map { leg in [self[leg].clCoordinate, self[leg + 1].clCoordinate] }
    }
}
