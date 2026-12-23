//
//  GPXImport+Placeholders.swift
//  OpenHikes
//
//  Fixes a logger writes for "no fix", which Web Mercator can still draw, and
//  the heights it writes for "no altitude", which the elevation figures can
//  still add up.
//

import Algorithms
import CoreLocation
import OpenHikesData

nonisolated extension GPXImport {
    /// How far a point must be from *both* neighbours to count as a teleport.
    static let teleportDistanceMeters = 100_000.0

    /// How close the two neighbours of a teleport must be to each other.
    static let teleportNeighborSpanMeters = 5000.0

    /// `points` without the placeholder fixes a logger writes for an epoch with
    /// no satellites, and with the heights it writes for one with no altitude
    /// emptied.
    ///
    /// - Exactly `(0, 0)` goes from every file. It is in the Gulf of Guinea, so
    ///   no trail is there.
    /// - In a recorded track, so does a point far from both neighbours while
    ///   those two are close to each other. The neighbours are the ones written,
    ///   so two bad points in a row are not repaired, and a point at either end
    ///   has only one and is left alone. Planned routes and waypoint-only files
    ///   are spared this rule: a real out-and-back can have stops that far apart.
    static func droppingPlaceholders(from points: [Point], isRecordedTrack: Bool) -> [Point] {
        droppingPlaceholderHeights(from: droppingPlaceholderFixes(from: points, isRecordedTrack: isRecordedTrack))
    }

    private static func droppingPlaceholderFixes(from points: [Point], isRecordedTrack: Bool) -> [Point] {
        let located = points.filter { $0.coordinate.latitude != 0 || $0.coordinate.longitude != 0 }
        guard isRecordedTrack, located.count > 2, let first = located.first, let last = located.last else {
            return located
        }
        var kept = [first]
        for window in located.windows(ofCount: 3) {
            let start = window.startIndex
            let (before, here, after) = (window[start].coordinate, window[start + 1], window[start + 2].coordinate)
            let isolated = RouteGeometry.distanceMeters(from: before, to: here.coordinate) > teleportDistanceMeters
                && RouteGeometry.distanceMeters(from: here.coordinate, to: after) > teleportDistanceMeters
                && RouteGeometry.distanceMeters(from: before, to: after) < teleportNeighborSpanMeters
            if !isolated { kept.append(here) }
        }
        kept.append(last)
        return kept
    }

    /// Empties the heights of ``PlausibleElevation/spikes(in:)``, which are
    /// inside the range ``point(_:)`` checks. After the fixes are dropped, so
    /// that a dropped fix is nobody's neighbour, and one segment at a time,
    /// because the heights either side of a pause are not neighbours.
    private static func droppingPlaceholderHeights(from points: [Point]) -> [Point] {
        let spikes = PlausibleElevation.spikes(in: points.map { ($0.coordinate, $0.elevation) })
        guard !spikes.isEmpty else { return points }
        return points.indices.map { index in
            let point = points[index]
            guard spikes.contains(index) else { return point }
            return Point(coordinate: point.coordinate, elevation: nil, time: point.time)
        }
    }
}
