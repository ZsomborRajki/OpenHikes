//
//  WatchFixFixture.swift
//  OpenHikesSharedTests
//
//  The synthetic fixes the watch and auto-pause suites walk on, built in one
//  place so that a change to `WatchRecordedFix` or `AutoPauseWatch.Fix` is one
//  edit rather than one a suite.
//
//  Each suite keeps its own start date and its own clock, and hands this the
//  moment a fix is taken: the journal suites step a second at a time, the
//  recovery and queue suites eight seconds or more, and what a test asserts
//  about time is read against that suite's own start.
//

import Foundation
@testable import OpenHikesShared

enum WatchFixFixture {
    /// Metres in a degree of latitude, on the sphere `WatchGeodesy` measures.
    static let metersPerDegree = WatchGeodesy.earthRadiusMeters * .pi / 180

    /// Where the recorded walk begins, and how far north it goes a step:
    /// about 11 m.
    static let walkLatitude = 47.55
    static let walkLongitude = 12.90
    static let walkStepDegrees = 0.0001

    /// A recorded fix `step` steps due north of the walk's start, at 5 m
    /// accuracy, which every gate keeps.
    static func walkingNorth(
        step: Int,
        at timestamp: Date,
        elevation: Double? = nil
    ) -> WatchRecordedFix {
        WatchRecordedFix(
            latitude: walkLatitude + Double(step) * walkStepDegrees,
            longitude: walkLongitude,
            timestamp: timestamp,
            horizontalAccuracy: 5,
            elevationMeters: elevation
        )
    }

    /// Where the auto-pause suites' path begins.
    static let trailheadLatitude = 47.63
    static let trailheadLongitude = 12.86

    /// An auto-pause fix `north` metres up the path from the trailhead.
    static func autoPause(
        north: Double,
        at timestamp: Date,
        accuracy: Double = 8,
        elevation: Double? = nil,
        speed: Double? = nil,
        motion: AutoPauseWatch.Motion = .unknown
    ) -> AutoPauseWatch.Fix {
        AutoPauseWatch.Fix(
            latitude: trailheadLatitude + north / metersPerDegree,
            longitude: trailheadLongitude,
            timestamp: timestamp,
            horizontalAccuracy: accuracy,
            elevation: elevation,
            speed: speed,
            motion: motion
        )
    }
}
