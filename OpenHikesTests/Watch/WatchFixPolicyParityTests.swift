//
//  WatchFixPolicyParityTests.swift
//  OpenHikesTests
//
//  Holds `WatchFixPolicy`'s thresholds to `RecordingFixPolicy`'s.
//
//  They are the same numbers because a hiker recording the same walk with a
//  watch and a phone should not end up with two tracks that disagree about
//  which fixes were real — one keeping a fix through the trees that the other
//  threw away. `WatchFixPolicy` restates them rather than importing them
//  because `RecordingFixPolicy` lives in this target and takes `CLLocation`s,
//  which the shared package deliberately cannot.
//
//  This is the gate that fails when one of them moves and the other does not.
//  It is deliberately *not* a claim that the two policies are the same policy:
//  the watch's has no speed gate and no course-change escape, because it takes
//  neither a speed nor a course. See `WatchFixPolicy`'s header for why those
//  two were left out rather than forgotten.
//
//  `WatchRouteTracker`'s matching is held to `RouteProfile`'s the same way,
//  for the same reason: a phone and a watch on one walk must not disagree
//  about whether the hiker is on the trail. The constants, the tie-break
//  bar they make and the rule that keeps a window's reading against a twin
//  outside it are spelled in both packages, because the shared one cannot
//  import `OpenHikesData`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

@Suite("Watch fix policy parity")
struct WatchFixPolicyParityTests {
    @Test("the accuracy ceiling is one number in two files")
    func accuracyCeilingMatches() {
        #expect(
            WatchFixPolicy.maximumHorizontalAccuracy
                == RecordingFixPolicy.maximumHorizontalAccuracy
        )
    }

    @Test("the displacement floor is one number in two files")
    func displacementFloorMatches() {
        #expect(WatchFixPolicy.minimumDisplacement == RecordingFixPolicy.minimumDisplacement)
    }

    @Test("the heartbeat interval is one number in two files")
    func heartbeatMatches() {
        #expect(WatchFixPolicy.maximumInterval == RecordingFixPolicy.maximumInterval)
    }

    @Test("the follow threshold is one number in two files")
    func followThresholdMatches() {
        #expect(
            WatchRouteTracker.matchThresholdMeters
                == RouteProfile.followMatchThresholdMeters
        )
    }

    @Test("the matcher's tie-break constants are one pair in two files")
    func tieBreakConstantsMatch() {
        #expect(WatchRouteTracker.tieBreakToleranceMeters == RouteProfile.tieBreakToleranceMeters)
        #expect(WatchRouteTracker.courseAgreementDegrees == RouteProfile.courseAgreementDegrees)
        #expect(WatchRouteTracker.continuityWindowMeters == RouteProfile.continuitySearchRadiusMeters)
    }

    /// Two constants equal can still make two bars: one capped at the match
    /// radius and one not (#1971). Closest distances either side of the two
    /// places the rule turns — where the tolerance reaches the radius, and
    /// the radius itself. The phone's bar takes its radius from the caller,
    /// because the photo matcher's is wider; the watch only follows, so it is
    /// held to the follow's.
    @Test(
        "the matcher's tie-break bar is one rule in two files",
        arguments: [0, 30, 54.9, 55, 55.1, 69, 74.9, 75, 75.1, 90, 500.0]
    )
    func tieBreakBarMatches(closestOffRouteMeters: Double) {
        #expect(
            WatchRouteTracker.tieBreakBar(closestOffRouteMeters: closestOffRouteMeters)
                == RouteProfile.tieBreakBar(
                    closestOffRouteMeters: closestOffRouteMeters,
                    matchRadius: RouteProfile.followMatchThresholdMeters
                )
        )
    }

    /// The second half of the bar: a twin the whole route finds does not
    /// carry the window away while the window's closest is tied with it.
    /// Pairs either side of the radius and of the tolerance.
    @Test(
        "keeping the window's reading is one rule in two files",
        arguments: [76, 80, 90, 94.9, 95, 95.1, 120.0], [55, 70, 74.9, 75, 75.1, 90.0]
    )
    func windowReadingMatches(windowClosest: Double, routeClosest: Double) {
        #expect(
            WatchRouteTracker.keepsWindowReading(
                windowClosestOffRouteMeters: windowClosest,
                routeClosestOffRouteMeters: routeClosest
            ) == RouteProfile.keepsWindowReading(
                windowClosestOffRouteMeters: windowClosest,
                routeClosestOffRouteMeters: routeClosest
            )
        )
    }

    /// The walk the rule came from, on both: out three kilometres and back
    /// `apart` metres east, matched heading north at the way out's 990th
    /// metre, then a fix `east` metres east of its first kilometre, heading
    /// east. Legs 5 m apart leave the twin tied and the reading where it was;
    /// 30 m apart make it nearer by more than the tolerance, and both move.
    @Test(
        "a phone and a watch read a twin outside the window alike",
        arguments: [(apart: 5.0, east: 78.0), (apart: 30.0, east: 100.0)]
    )
    func twinOutsideTheWindowReadsAlike(apart: Double, east: Double) throws {
        let metersPerDegreeLatitude = 111_320.0
        let metersPerDegreeLongitude = metersPerDegreeLatitude * cos(47 * Double.pi / 180)
        func place(north: Double, east: Double = 0) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(
                latitude: 47 + north / metersPerDegreeLatitude,
                longitude: 12 + east / metersPerDegreeLongitude
            )
        }
        let line = stride(from: 0.0, through: 3000, by: 100).map { place(north: $0) }
            + stride(from: 3000.0, through: 0, by: -100).map { place(north: $0, east: apart) }
        let profile = RouteProfile(route: line.map { RouteCoordinate($0) })
        var tracker = WatchRouteTracker(WatchTrailPackage(
            hikeID: UUID(),
            title: "Out and back",
            tintHex: "#1B7F3B",
            totalDistanceMeters: profile.totalDistanceMeters,
            points: line.map { WatchTrailPoint(latitude: $0.latitude, longitude: $0.longitude) }
        ))
        let start = place(north: 990)
        let fix = place(north: 1000, east: east)

        let anchor = try #require(profile.nearestPoint(to: start, heading: 0))
        let phone = try #require(profile.nearestPoint(to: fix, near: anchor.distanceAlongRoute, heading: 90))
        _ = tracker.advance(latitude: start.latitude, longitude: start.longitude, courseDegrees: 0)
        let watchFix = tracker.advance(latitude: fix.latitude, longitude: fix.longitude, courseDegrees: 90)
        let watch = try #require(watchFix)

        #expect(
            watch.distanceAlongRouteMeters.isApproximatelyEqual(to: phone.distanceAlongRoute, absoluteTolerance: 1),
            "watch \(watch.distanceAlongRouteMeters), phone \(phone.distanceAlongRoute)"
        )
        #expect(watch.isOnTrail == (phone.offRouteMeters <= RouteProfile.followMatchThresholdMeters))
    }
}
