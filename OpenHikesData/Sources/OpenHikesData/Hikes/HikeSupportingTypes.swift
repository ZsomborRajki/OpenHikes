//
//  HikeSupportingTypes.swift
//  OpenHikesData
//
//  Value types stored inline by SwiftData as part of a Hike, the
//  elevation-profile sample type derived from a route, and the coordinate
//  geometry every route-matching path shares.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared

/// One point on the elevation profile: metres from start vs. elevation in
/// metres.
///
/// Identified by its distance and not a `UUID`, because the chart's `ForEach`
/// diffs by `id`, and a fresh identity would make every rebuild of the same
/// route a wholesale replacement. ``repeatIndex`` completes it, since two
/// samples can share a distance: the fixes either side of a pause
/// (``RouteBoundary``), or two recorded at one place.
///
/// The index is counted once, over the route's own samples, so a sample keeps
/// it as a recording grows and when a long route is thinned to
/// ``RouteProfile/plottedSampleBudget``. An identity names one height for good.
nonisolated public struct ElevationSample: Identifiable, Equatable, Sendable {
    public struct Identity: Hashable, Sendable {
        public let distanceMeters: Double
        public let repeatIndex: Int
    }

    public var id: Identity { Identity(distanceMeters: distanceMeters, repeatIndex: repeatIndex) }
    public let distanceMeters: Double
    public let elevation: Double
    /// Whether a pause falls between this sample and the one plotted before it,
    /// which is what tells the two samples at a join apart.
    public let resumesAfterPause: Bool
    /// How many of the route's samples (its points with a height) before this
    /// one stand at the same distance. Only ``RouteProfile`` sets it, because
    /// only the whole route knows what came before.
    public let repeatIndex: Int

    init(distanceMeters: Double, elevation: Double, resumesAfterPause: Bool, repeatIndex: Int) {
        self.distanceMeters = distanceMeters
        self.elevation = elevation
        self.resumesAfterPause = resumesAfterPause
        self.repeatIndex = repeatIndex
    }
}

/// How a fix was moving, where Core Motion judged it was not on foot:
/// automotive, cycling or otherwise not walking
/// (``RecordingPoint/routeCoordinate``).
///
/// Read by ``RouteCarriedEnds`` alone, which finds the drive a recording was
/// left running through so *Edit Route* can offer to cut it off. No statistic,
/// chart, breakdown or export consults it. Do not remove it as little used:
/// Core Motion's judgement cannot be reconstructed after the fact, so a hike
/// recorded without the tag has lost it for good.
nonisolated public enum RouteMotion: String, Codable, Hashable, Sendable {
    case nonPedestrian = "nonPedestrian"
}

/// Where a track point's position came from, where it was not a measurement.
/// `nil` means measured.
///
/// `inferred` says that nothing was observed over the stretch *leading to* this
/// point: the line follows the mapped trail ``TrailMatcher`` bridged the gap
/// with, runs straight, or was drawn by the hiker in *Edit Route*. The mark
/// sits on the end of the stretch because that is the end that survives joining
/// consecutive legs.
nonisolated public enum RouteProvenance: String, Codable, Hashable, Sendable {
    case inferred = "inferred"
}

/// Why a track point does not continue the stretch before it. `nil` means that
/// it does.
///
/// `paused` says the recording was paused over the stretch *leading to* this
/// point, by the hiker, by Auto-Pause or by a GPX `<trkseg>` break. Not
/// ``RouteProvenance/inferred``: nothing was *meant* to be observed there, so
/// ``TrailMatcher/isGap(from:to:)`` never bridges it.
///
/// A paused leg is not distance, and it is not trail. It adds nothing to a
/// route's length (``RouteCoordinate/legMeters(from:)``), so on
/// ``RouteProfile``'s axis the two recorded pieces meet at one distance, and no
/// fix or place is ever matched onto it: a hiker in the car park the recording
/// drove through is not on the trail.
nonisolated public enum RouteBoundary: String, Codable, Hashable, Sendable {
    case paused = "paused"
}

/// A single Codable track point. Stored inline by SwiftData as part of ``Hike/route``.
nonisolated public struct RouteCoordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var elevation: Double?
    public var timestamp: Date?
    public var motion: RouteMotion?
    public var provenance: RouteProvenance?
    public var boundary: RouteBoundary?

    public init(
        latitude: Double,
        longitude: Double,
        elevation: Double? = nil,
        timestamp: Date? = nil,
        motion: RouteMotion? = nil,
        provenance: RouteProvenance? = nil,
        boundary: RouteBoundary? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.elevation = elevation
        self.timestamp = timestamp
        self.motion = motion
        self.provenance = provenance
        self.boundary = boundary
    }

    public init(_ coordinate: CLLocationCoordinate2D) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    public var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Whether this point's position was reasoned about rather than measured.
    public var isInferred: Bool { provenance == .inferred }

    /// Whether the recording was paused over the stretch arriving at this
    /// point.
    public var isPauseBoundary: Bool { boundary == .paused }

    /// The length of the leg arriving at this point from `previous`: the
    /// great-circle distance between them, or nothing when a pause opened it
    /// (``RouteBoundary``). Every sum along a stored route takes its legs from
    /// here, or a hike's figures disagree with its chart.
    public func legMeters(from previous: Self) -> Double {
        isPauseBoundary ? 0 : RouteGeometry.distanceMeters(from: previous.clCoordinate, to: clCoordinate)
    }
}

nonisolated public extension [RouteCoordinate] {
    /// The route as Core Location coordinates, for the tile work that plans
    /// against them. Checks every 255 points whether the task doing it was
    /// cancelled, because a stored route can be tens of thousands of points and
    /// a hiker can walk away from all of that work. Never throws outside a
    /// task.
    func clCoordinates() throws(CancellationError) -> [CLLocationCoordinate2D] {
        var coordinates: [CLLocationCoordinate2D] = []
        coordinates.reserveCapacity(count)
        for (index, point) in enumerated() {
            if index.isMultiple(of: 255), Task.isCancelled { throw CancellationError() }
            coordinates.append(point.clCoordinate)
        }
        return coordinates
    }

    /// The length of the line through these points, in metres, less every leg a
    /// pause opened (``RouteCoordinate/legMeters(from:)``).
    var lengthMeters: Double {
        adjacentPairs().reduce(0) { total, leg in
            total + leg.1.legMeters(from: leg.0)
        }
    }
}

/// ``Geodesy`` on Core Location coordinates, and what only the phone needs
/// beside it.
nonisolated public enum RouteGeometry {
    /// Ground metres in one degree of latitude and, scaled by the cosine of the
    /// latitude, in one degree of longitude:
    /// ``Mercator/equatorialCircumferenceMeters`` over 360, rounded.
    ///
    /// A degree of latitude runs from about 110_570 m at the equator to 111_690
    /// m at the poles, so this is only for sizing a buffer much larger than
    /// that spread. Anything that has to be right on the ground goes through
    /// ``distanceMeters(from:to:)``.
    public static let metersPerDegreeLatitude: Double = 111_320

    /// Ground metres in one degree of longitude at `latitude` (in degrees), on
    /// the terms of ``metersPerDegreeLatitude``. It reaches zero at a pole, so
    /// a caller that divides by it keeps its own guard there.
    public static func metersPerDegreeLongitude(atLatitude latitude: Double) -> Double {
        metersPerDegreeLatitude * cos(latitude * .pi / 180)
    }

    /// Great-circle distance without allocating Core Location objects per leg.
    public static func distanceMeters(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Double {
        Geodesy.distanceMeters(
            fromLatitude: start.latitude,
            longitude: start.longitude,
            toLatitude: end.latitude,
            longitude: end.longitude
        )
    }

    /// The length of the line through `coordinates`: each consecutive pair's
    /// ``distanceMeters(from:to:)``, summed. Zero for fewer than two points.
    public static func lengthMeters(of coordinates: [CLLocationCoordinate2D]) -> Double {
        coordinates.adjacentPairs().reduce(0) { total, leg in
            total + distanceMeters(from: leg.0, to: leg.1)
        }
    }

    /// ``Geodesy/localOffset(fromLatitude:longitude:toLatitude:longitude:)``.
    public static func localOffset(
        from origin: CLLocationCoordinate2D,
        to coordinate: CLLocationCoordinate2D
    ) -> (x: Double, y: Double) {
        Geodesy.localOffset(
            fromLatitude: origin.latitude,
            longitude: origin.longitude,
            toLatitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }

    /// Projects `coordinate` onto the segment between `start` and `end`. Live
    /// follow (``RouteProfile``), trail matching, and surface and difficulty
    /// attribution all use this one, so that they agree on what is on the
    /// route.
    public static func project(
        _ coordinate: CLLocationCoordinate2D,
        onSegmentFrom start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Geodesy.SegmentProjection {
        Geodesy.project(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            onSegmentFromLatitude: start.latitude,
            longitude: start.longitude,
            toLatitude: end.latitude,
            longitude: end.longitude
        )
    }

    public static func interpolate(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        fraction: Double
    ) -> CLLocationCoordinate2D {
        let bounded = min(max(fraction, 0), 1)
        let longitude = start.longitude
            + normalizedLongitudeDelta(end.longitude - start.longitude)
                * bounded
        return CLLocationCoordinate2D(
            latitude: start.latitude
                + (end.latitude - start.latitude) * bounded,
            longitude: normalizedLongitude(longitude)
        )
    }

    /// Brings a longitude difference back into `-180...180`.
    public static func normalizedLongitudeDelta(_ delta: Double) -> Double {
        Geodesy.normalizedLongitudeDelta(delta)
    }

    /// Longitude brought back into `[-180, 180)`.
    public static func normalizedLongitude(_ longitude: Double) -> Double {
        var normalized = longitude.truncatingRemainder(dividingBy: 360)
        if normalized >= 180 { normalized -= 360 }
        if normalized < -180 { normalized += 360 }
        return normalized
    }

    /// The smallest absolute angle between two compass bearings, 0…180°.
    public static func bearingDifference(_ first: Double, _ second: Double) -> Double {
        Geodesy.bearingDifference(first, second)
    }

    /// The compass bearing from `start` to `end`, in `0..<360`, read in
    /// `start`'s tangent plane (``localOffset(from:to:)``).
    public static func bearing(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Double {
        let offset = localOffset(from: start, to: end)
        return Geodesy.bearing(east: offset.x, north: offset.y)
    }
}
