//
//  ElevationAccumulator+Route.swift
//  OpenHikesData
//

import OpenHikesShared

nonisolated public extension ElevationAccumulator {
    /// Feeds one route point's height in, closing the run in progress first
    /// when the point arrives across a pause: a rise in a lift or a car is not
    /// ground anyone walked. The resumed height still counts toward the
    /// extremes and starts the next run. The watch ends its run there too, and
    /// every climb the phone counts goes through here, so the two agree on the
    /// same walk.
    mutating func record(_ point: RouteCoordinate) {
        if point.isPauseBoundary { endRun() }
        record(point.elevation)
    }
}
