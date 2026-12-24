//
//  TrailMatcher+Interpolation.swift
//  OpenHikes
//
//  Builds RecordingPoint arrays interpolated along matched route coordinates.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

nonisolated extension TrailMatcher {
    /// `coordinates` without any point within
    /// ``minimumCoordinateDistanceMeters`` of the one kept before it, which
    /// would be a leg of no length. Every line the matcher and the maker's
    /// router build is thinned here.
    static func deduplicated(_ coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var kept: [CLLocationCoordinate2D] = []
        kept.reserveCapacity(coordinates.count)
        for coordinate in coordinates {
            if let previous = kept.last,
               RouteGeometry.distanceMeters(from: previous, to: coordinate) <= minimumCoordinateDistanceMeters {
                continue
            }
            kept.append(coordinate)
        }
        return kept
    }

    static func recordingPoints(
        along rawCoordinates: [CLLocationCoordinate2D],
        from start: RecordingPoint,
        to end: RecordingPoint,
        inferred: Bool = false
    ) -> [RecordingPoint] {
        var coordinates = deduplicated([start.coordinate] + rawCoordinates + [end.coordinate])
        if coordinates.count < 2 {
            coordinates = [start.coordinate, end.coordinate]
        }
        // `distances[i]` is how far along the route `coordinates[i]` sits.
        let distances = coordinates.adjacentPairs().reductions(0.0) { traveled, leg in
            traveled + RouteGeometry.distanceMeters(from: leg.0, to: leg.1)
        }
        let total = distances.last ?? 0
        let duration = end.timestamp.timeIntervalSince(start.timestamp)
        let lastIndex = coordinates.count - 1

        // Between two fixes Core Motion called stationary, the points say so
        // too: ``RecordingDistanceAccumulator`` reads a run of stationary
        // fixes, and one unflagged point ends it, so the saved distance would
        // keep a stationary window the live readout retracted. Never across an
        // inferred stretch, where nothing was observed between the two.
        let shared = start.flags.intersection(end.flags)
        var flags = start.flags.union(end.flags).intersection(.nonPedestrian)
        if !inferred { flags.formUnion(shared.intersection(.motionStationary)) }
        // Not on the first point, because these two describe the stretch
        // arriving at a point, and the leg before arrived at that one. Between
        // two carried fixes a bend the match adds is carried too, or it would
        // be read as standing still.
        var arrivingFlags = flags.union(shared.intersection(.carried))
        if inferred { arrivingFlags.insert(.inferred) }

        return coordinates.indices.map { index in
            let fraction = total > 0 ? distances[index] / total : Double(index) / Double(lastIndex)
            // The fix this point is, where it is one of the two ends.
            let fix: RecordingPoint? = index == 0 ? start : (index == lastIndex ? end : nil)
            var elevation = fix?.elevation
            if let startElevation = start.elevation, let endElevation = end.elevation {
                elevation = startElevation + (endElevation - startElevation) * fraction
            }
            return RecordingPoint(
                latitude: coordinates[index].latitude,
                longitude: coordinates[index].longitude,
                timestamp: start.timestamp.addingTimeInterval(duration * fraction),
                horizontalAccuracy: start.horizontalAccuracy
                    + (end.horizontalAccuracy - start.horizontalAccuracy) * fraction,
                elevation: elevation,
                course: fix?.course,
                speed: fix?.speed,
                flags: (index == 0 ? flags : arrivingFlags).union(fix?.flags ?? [])
            )
        }
    }
}
