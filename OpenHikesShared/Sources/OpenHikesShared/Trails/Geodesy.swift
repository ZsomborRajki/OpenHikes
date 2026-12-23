//
//  Geodesy.swift
//  OpenHikesShared
//
//  Distances, offsets, projections and bearings on the globe, written once for
//  the phone, the widget and the watch. On plain `Double`s, because this
//  package imports no Core Location: `RouteGeometry` in `OpenHikesData` offers
//  the same on its coordinates.
//

import Foundation

public enum Geodesy {
    /// The mean radius (IUGG). Not the equatorial one
    /// ``Mercator/equatorialCircumferenceMeters`` is measured with, which makes
    /// a degree about 125 m longer.
    public static let earthRadiusMeters = 6_371_008.8

    /// The great-circle distance.
    public static func distanceMeters(
        fromLatitude startLatitude: Double,
        longitude startLongitude: Double,
        toLatitude endLatitude: Double,
        longitude endLongitude: Double
    ) -> Double {
        let startRadians = startLatitude * .pi / 180
        let endRadians = endLatitude * .pi / 180
        let latitudeDelta = (endLatitude - startLatitude) * .pi / 180
        let longitudeDelta = normalizedLongitudeDelta(
            endLongitude - startLongitude
        ) * .pi / 180
        let latitudeTerm = sin(latitudeDelta / 2)
        let longitudeTerm = sin(longitudeDelta / 2)
        let haversine = latitudeTerm * latitudeTerm
            + cos(startRadians) * cos(endRadians) * longitudeTerm * longitudeTerm
        // Not `clamped(to:)`, which would read a coordinate that is not a
        // number as 0 m away. `min` and `max` pass the NaN on.
        let bounded = min(max(haversine, 0), 1)
        return 2 * earthRadiusMeters * atan2(sqrt(bounded), sqrt(1 - bounded))
    }

    /// Local tangent-plane offset in meters, east and north of the origin, the
    /// short way round across the antimeridian. For ground near the origin.
    public static func localOffset(
        fromLatitude originLatitude: Double,
        longitude originLongitude: Double,
        toLatitude latitude: Double,
        longitude: Double
    ) -> (x: Double, y: Double) {
        let originRadians = originLatitude * .pi / 180
        let longitudeDelta = normalizedLongitudeDelta(longitude - originLongitude)
        return (
            x: longitudeDelta * .pi / 180 * earthRadiusMeters * cos(originRadians),
            y: (latitude - originLatitude) * .pi / 180 * earthRadiusMeters
        )
    }

    /// Where a fix falls on one segment, measured in the fix's own tangent
    /// plane, so that the projection is exact where it matters.
    public struct SegmentProjection: Equatable, Sendable {
        /// How far along the segment the closest point is, clamped to `0...1`:
        /// a fix past either end is nearest that end.
        public let fraction: Double
        /// From the fix to that closest point, in meters.
        public let offRouteMeters: Double
        /// The segment's east and north components, so that only a caller that
        /// needs a bearing pays for the `atan2`.
        public let dx: Double
        public let dy: Double

        /// The way the segment runs: ``Geodesy/bearing(east:north:)``.
        public var bearingDegrees: Double { Geodesy.bearing(east: dx, north: dy) }
    }

    public static func project(
        latitude: Double,
        longitude: Double,
        onSegmentFromLatitude startLatitude: Double,
        longitude startLongitude: Double,
        toLatitude endLatitude: Double,
        longitude endLongitude: Double
    ) -> SegmentProjection {
        let start = localOffset(
            fromLatitude: latitude,
            longitude: longitude,
            toLatitude: startLatitude,
            longitude: startLongitude
        )
        let end = localOffset(
            fromLatitude: latitude,
            longitude: longitude,
            toLatitude: endLatitude,
            longitude: endLongitude
        )
        var dx = end.x - start.x
        // Each end is wrapped the short way round the fix on its own. A segment
        // that straddles the meridian opposite the fix has its ends wrapped to
        // opposite edges of the plane, so its difference runs the long way
        // round the world, through the fix, and a trail half a world away would
        // read as underfoot. A run of more than half a turn is that, so it is
        // taken the short way.
        let halfTurn = Double.pi * earthRadiusMeters * cos(latitude * .pi / 180)
        if dx > halfTurn { dx -= 2 * halfTurn } else if dx < -halfTurn { dx += 2 * halfTurn }
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        let fraction = lengthSquared > 0
            ? (-(start.x * dx + start.y * dy) / lengthSquared).clamped(to: 0...1)
            : 0
        return SegmentProjection(
            fraction: fraction,
            offRouteMeters: hypot(start.x + fraction * dx, start.y + fraction * dy),
            dx: dx,
            dy: dy
        )
    }

    /// The compass bearing of a local east/north offset, in `0..<360`:
    /// north 0°, east 90°, west 270°. A zero offset reads as 0°.
    public static func bearing(east: Double, north: Double) -> Double {
        let degrees = atan2(east, north) * 180 / .pi
        // `atan2` answers −180…180; −0 and a rounding up to 360 both land on 0.
        let wrapped = degrees < 0 ? degrees + 360 : degrees
        return wrapped >= 360 ? 0 : wrapped
    }

    /// The smallest absolute angle between two compass bearings, 0…180°.
    public static func bearingDifference(_ first: Double, _ second: Double) -> Double {
        let delta = abs(first - second).truncatingRemainder(dividingBy: 360)
        return delta > 180 ? 360 - delta : delta
    }

    /// Brings a longitude difference back into `-180...180`.
    public static func normalizedLongitudeDelta(_ delta: Double) -> Double {
        var normalized = delta.truncatingRemainder(dividingBy: 360)
        if normalized > 180 { normalized -= 360 }
        if normalized < -180 { normalized += 360 }
        return normalized
    }
}
