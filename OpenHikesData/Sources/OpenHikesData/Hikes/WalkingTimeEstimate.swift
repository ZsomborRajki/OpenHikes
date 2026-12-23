//
//  WalkingTimeEstimate.swift
//  OpenHikesData
//
//  How long a route takes on foot when nobody has walked it with a clock.
//
//  The rule is DIN 33466, which the German, Austrian and Swiss Alpine clubs
//  sign their paths with: 4 km/h on the flat, 300 m/h up and 500 m/h down. The
//  horizontal and the vertical times are not added, because a hiker climbing is
//  also moving forward: the larger counts in full and the smaller at half. Not
//  Naismith's rule, which ignores descent.
//
//  An estimate, for a fit adult taking no breaks, and never to be shown as a
//  measurement.
//

import Foundation

nonisolated public enum WalkingTimeEstimate {
    /// Horizontal pace on the flat, in metres per hour.
    public static let flatMetersPerHour = 4000.0
    public static let ascentMetersPerHour = 300.0
    public static let descentMetersPerHour = 500.0

    /// DIN 33466's walking time for a route of this length and relief, in
    /// seconds. Negative and non-finite inputs count as zero.
    public static func seconds(
        distanceMeters: Double,
        ascentMeters: Double,
        descentMeters: Double
    ) -> TimeInterval {
        let horizontal = sanitized(distanceMeters) / flatMetersPerHour
        let vertical = sanitized(ascentMeters) / ascentMetersPerHour
            + sanitized(descentMeters) / descentMetersPerHour
        let hours = max(horizontal, vertical) + min(horizontal, vertical) / 2
        return hours * 3600
    }

    private static func sanitized(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }
}
