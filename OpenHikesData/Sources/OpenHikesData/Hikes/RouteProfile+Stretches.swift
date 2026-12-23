//
//  RouteProfile+Stretches.swift
//  OpenHikesData
//
//  A walk's covered distances, as lines a map can draw. On the profile's axis a
//  pause is a single distance (``RouteBoundary``), so one unbroken range can
//  hold one, and the line has to be split where the route is.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared

nonisolated public extension RouteProfile {
    /// The line cut at its pauses, for a reader that holds only the profile.
    var trailRuns: TrailRuns {
        // A paused leg leaves point `i`; the pause is named on the point it
        // arrives at, `i + 1`.
        TrailRuns(pointCount: coordinates.count, pauseIndices: pausedSegments.map { $0 + 1 })
    }

    /// The route between two distances, as one line per recorded piece, with
    /// the range's own ends interpolated onto the route. Empty for a range with
    /// no length.
    ///
    /// The start is read off the leg the range starts on, because
    /// ``coordinate(atDistance:)`` at a pause's own distance answers the fix
    /// *before* the pause. The end is clamped to the route's length: a range
    /// stored on a longer axis would take in every point to the last one, which
    /// on a route that ends on a pause is the lone fix across the drive.
    func stretches(covering range: ClosedRange<Double>) -> [[CLLocationCoordinate2D]] {
        let upper = min(range.upperBound, totalDistanceMeters)
        guard upper > range.lowerBound,
              let end = coordinate(atDistance: upper)
        else { return [] }
        let first = distances.partitioningIndex { $0 > range.lowerBound }
        let last = distances.partitioningIndex { $0 >= upper }
        guard let start = start(of: range.lowerBound, onLegArrivingAt: first) else { return [] }

        // A paused leg has no length, so no bound falls strictly inside one,
        // and a pause can only lie between two of the points in the middle.
        var pieces: [[CLLocationCoordinate2D]] = []
        var piece: [CLLocationCoordinate2D] = [start]
        for index in first..<max(first, last) {
            if index > first, pausedSegments.contains(index - 1) {
                pieces.append(piece)
                piece = []
            }
            piece.append(coordinates[index])
        }
        piece.append(end)
        pieces.append(piece)
        return pieces.filter { $0.count > 1 }
    }

    /// On the leg arriving at `index`, the first point past `distance`.
    private func start(of distance: Double, onLegArrivingAt index: Int) -> CLLocationCoordinate2D? {
        guard index > 0, index < coordinates.count else { return coordinate(atDistance: distance) }
        let length = distances[index] - distances[index - 1]
        guard length > 0 else { return coordinates[index] }
        return RouteGeometry.interpolate(
            from: coordinates[index - 1],
            to: coordinates[index],
            fraction: (distance - distances[index - 1]) / length
        )
    }
}
