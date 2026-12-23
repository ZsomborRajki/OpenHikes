//
//  RecordingModels.swift
//  OpenHikes
//
//  Pure recording values and the fix-acceptance policy.

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import RealModule

nonisolated struct RecordingPointFlags: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt32

    static let resumed = Self(rawValue: 1 << 0)
    static let widgetSourced = Self(rawValue: 1 << 2)
    static let motionStationary = Self(rawValue: 1 << 3)
    static let nonPedestrian = Self(rawValue: 1 << 4)
    /// The stretch of route leading to this point was crossed without a fix,
    /// and its geometry is whatever ``TrailMatcher`` could justify: a mapped
    /// trail, or a straight line.
    ///
    /// A property of the segment, carried on its end point. That is what lets
    /// a two-point line across a gap be marked at all, and it survives the
    /// join between legs. Never set on a fix as it arrives.
    static let inferred = Self(rawValue: 1 << 5)
    /// The stretch of route leading to this point is ground a walk along a
    /// trail had already covered when a recording took over from it
    /// (``RecordingSeed``), so its length is known, and counts in full.
    ///
    /// Without it, a tight bend of the trail's line can stay inside the small
    /// area ``RecordingDistanceAccumulator`` reads as a hiker standing still
    /// and would retract. A property of the segment, as ``inferred`` is, and
    /// never set on a fix as it arrives.
    static let carried = Self(rawValue: 1 << 6)
}

nonisolated struct RecordingPoint: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let timestamp: Date
    var elevation: Double?
    let horizontalAccuracy: Double
    let course: Double?
    let speed: Double?
    var flags: RecordingPointFlags

    init(
        latitude: Double,
        longitude: Double,
        timestamp: Date,
        horizontalAccuracy: Double,
        elevation: Double? = nil,
        course: Double? = nil,
        speed: Double? = nil,
        flags: RecordingPointFlags = []
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.elevation = elevation
        self.horizontalAccuracy = horizontalAccuracy
        self.course = course
        self.speed = speed
        self.flags = flags
    }

    init(location: CLLocation, flags: RecordingPointFlags = []) {
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        timestamp = location.timestamp
        horizontalAccuracy = location.horizontalAccuracy
        course = LocationFixPolicy.course(of: location)
        speed = location.speed >= 0 ? location.speed : nil
        self.flags = flags

        // The same rule as the barometric filter's.
        elevation = RecordingElevationFilter.trustedAltitude(of: location)
    }

    init(sharedFix: SharedRecordingFix) {
        latitude = sharedFix.latitude
        longitude = sharedFix.longitude
        timestamp = sharedFix.timestamp
        elevation = sharedFix.elevation
        horizontalAccuracy = sharedFix.horizontalAccuracy
        course = sharedFix.course
        speed = sharedFix.speed
        flags = [.widgetSourced]
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var routeCoordinate: RouteCoordinate {
        RouteCoordinate(
            latitude: latitude,
            longitude: longitude,
            elevation: elevation,
            timestamp: timestamp,
            motion: flags.contains(.nonPedestrian)
                ? .nonPedestrian
                : nil,
            provenance: flags.contains(.inferred) ? .inferred : nil,
            // Without it a saved route could not say that a walk with an
            // hour's lunch in it was ever interrupted. See ``RouteBoundary``.
            boundary: flags.contains(.resumed) ? .paused : nil
        )
    }
}

/// The purpose keys the app asks Core Location for temporary full accuracy
/// with.
///
/// The same spelling has to be a key of
/// `NSLocationTemporaryUsageDescriptionDictionary` in `OpenHikes/Info.plist`:
/// with either renamed alone the code compiles, and a recording quietly never
/// gets full accuracy. `InfoPlistContractTests` holds the two together.
nonisolated enum LocationPurposeKey {
    static let recordHike = "RecordHike"
}

nonisolated enum RecordingFixPolicy {
    static let maximumHorizontalAccuracy: CLLocationAccuracy = 50
    /// See ``MovementThresholds/maximumOnFootSpeed``, which a saved route's
    /// statistics read too.
    static let maximumSpeed = MovementThresholds.maximumOnFootSpeed
    static let minimumDisplacement: CLLocationDistance = 5
    static let maximumInterval: TimeInterval = 10
    static let bearingChangeDegrees = 15.0
    private static let displacementGateFraction = 0.5
    private static let speedToleranceBase: CLLocationSpeed = 2
    private static let speedToleranceFraction = 0.35

    static func accepts(
        _ location: CLLocation,
        after previous: RecordingPoint?,
        motionState: RecordingMotionState = .unknown,
        now: Date = .now
    ) -> Bool {
        guard LocationFixPolicy.accepts(
            location,
            maximumAge: LocationFixPolicy.foregroundMaximumAge,
            maximumHorizontalAccuracy: maximumHorizontalAccuracy,
            now: now
        ), Mercator.isRepresentable(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude
        ) else { return false }

        guard let previous else { return true }

        let interval = location.timestamp.timeIntervalSince(previous.timestamp)
        guard interval > 0 else { return false }

        let displacement = RouteGeometry.distanceMeters(
            from: previous.coordinate,
            to: location.coordinate
        )
        let impliedSpeed = displacement / interval
        // The `interval` term keeps a bad first fix from locking the recording
        // out. A cold start can claim an accuracy inside the filter and sit
        // much further out, and every good fix after it then implies a speed
        // no walk supports: around 19 s of the walk lost for an anchor 150 m
        // out.
        //
        // Little is given up. A teleport amid a live stream is still refused,
        // and past `maximumInterval` the speed test only ever delayed one. The
        // `interval > 0` guard above still refuses a reordered pair.
        if impliedSpeed > maximumSpeed,
           motionState != .nonPedestrian,
           !reportedSpeed(location.speed, corroborates: impliedSpeed),
           interval < maximumInterval { return false }

        let displacementGate = max(
            minimumDisplacement,
            location.horizontalAccuracy * displacementGateFraction
        )
        if displacement >= displacementGate || interval >= maximumInterval { return true }

        guard let previousCourse = previous.course,
              let nextCourse = LocationFixPolicy.course(of: location)
        else { return false }
        return RouteGeometry.bearingDifference(previousCourse, nextCourse) > bearingChangeDegrees
    }

    /// Whether the speed the receiver reports bears out the speed two fixes
    /// imply: within `speedToleranceBase` of it or `speedToleranceFraction` of
    /// it, whichever is wider, the edge included.
    ///
    /// A negative reported speed is Core Location's *unavailable*, and bears
    /// out nothing. An implied speed that is not finite is refused before the
    /// comparison, which takes only a finite tolerance.
    ///
    /// Not private, so that its suite can stand on the edge exactly, which a
    /// fix's measured displacement never lands on.
    static func reportedSpeed(
        _ reported: CLLocationSpeed,
        corroborates implied: CLLocationSpeed
    ) -> Bool {
        guard reported >= 0, implied.isFinite else { return false }
        let tolerance = max(speedToleranceBase, implied * speedToleranceFraction)
        return reported.isApproximatelyEqual(to: implied, absoluteTolerance: tolerance)
    }
}
