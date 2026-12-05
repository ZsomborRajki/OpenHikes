//
//  WatchRouteTrackerMatchRadiusTieTests.swift
//  OpenHikesSharedTests
//
//  The watch's tie-break never trades a leg on the trail for one off it
//  (#1971), the rule `RouteProfile` keeps on the phone
//  (`RouteProfileMatchRadiusTieTests`). Every leg within the tolerance of the
//  closest used to compete on course, continuity and the scan's order, so a
//  fix 69 m from one leg, on the trail, could be read 83 m off by a leg
//  further out, and the screen said "off the trail" beside a trail.
//

import Foundation
@testable import OpenHikesShared
import RealModule
import Testing

@Suite("Watch route tracker: the tie-break keeps to the match radius")
struct WatchRouteTrackerMatchRadiusTieTests {
    private static let metersPerDegreeLatitude = WatchGeodesy.earthRadiusMeters * .pi / 180
    private static let metersPerDegreeLongitude = metersPerDegreeLatitude * cos(47 * Double.pi / 180)
    private static let north = 0.0

    private static func point(north: Double, east: Double = 0) -> WatchTrailPoint {
        WatchTrailPoint(
            latitude: 47 + north / metersPerDegreeLatitude,
            longitude: 12 + east / metersPerDegreeLongitude
        )
    }

    private static func package(_ points: [WatchTrailPoint]) -> WatchTrailPackage {
        WatchTrailPackage(
            hikeID: UUID(),
            title: "Two legs",
            tintHex: "#1B7F3B",
            // As measured, so a reading is in the line's own metres.
            totalDistanceMeters: 0,
            points: points
        )
    }

    /// Due north for two hundred metres, a point every hundred. A fix beside
    /// the second leg and a little past the middle point projects square onto
    /// that leg, and onto the first leg only at its end, which the scan meets
    /// first and which lies nearer the start.
    private static var straight: WatchTrailPackage {
        package([0, 100, 200].map { Self.point(north: $0) })
    }

    /// 69 m beside the second leg, 46 m past the middle point: 83 m from the
    /// first leg's end, inside the tolerance of the 69 m projection.
    private static let besideSecondLeg = Self.point(north: 146, east: 69)

    @Test("A first fix with a leg on the trail is not read off it")
    func firstFixKeepsToTheRadius() throws {
        var tracker = WatchRouteTracker(Self.straight)
        // Hoisted out of `#require`, whose closure cannot call a mutating
        // member.
        let fix = tracker.advance(latitude: Self.besideSecondLeg.latitude, longitude: Self.besideSecondLeg.longitude)
        let reading = try #require(fix)

        #expect(reading.isOnTrail, "\(reading.offRouteMeters) m off")
        #expect(reading.offRouteMeters.isApproximatelyEqual(to: 69, absoluteTolerance: 1))
        #expect(reading.distanceAlongRouteMeters.isApproximatelyEqual(to: 146, absoluteTolerance: 1))
    }

    /// The anchor at the start is nearer the first leg's end than the second
    /// leg's projection, with a course or without one, since both legs run
    /// north.
    @Test("A fix with a leg on the trail is not read off it by continuity", arguments: [nil, 0] as [Double?])
    func continuityKeepsToTheRadius(courseDegrees: Double?) throws {
        var tracker = WatchRouteTracker(Self.straight)
        let start = Self.point(north: 0)
        _ = tracker.advance(latitude: start.latitude, longitude: start.longitude, courseDegrees: Self.north)
        let fix = tracker.advance(
            latitude: Self.besideSecondLeg.latitude,
            longitude: Self.besideSecondLeg.longitude,
            courseDegrees: courseDegrees
        )
        let reading = try #require(fix)

        #expect(reading.isOnTrail, "\(reading.offRouteMeters) m off")
        #expect(reading.offRouteMeters.isApproximatelyEqual(to: 69, absoluteTolerance: 1))
        #expect(reading.distanceAlongRouteMeters.isApproximatelyEqual(to: 146, absoluteTolerance: 1))
    }

    /// West for a hundred metres, then south for a hundred. A hiker heading
    /// south-south-east is going the second leg's way and not the first's,
    /// and stands 85 m from the second and 70 m from the first.
    @Test("A fix with a leg on the trail is not read off it by the course")
    func courseKeepsToTheRadius() throws {
        var tracker = WatchRouteTracker(Self.package([
            Self.point(north: 100, east: 100),
            Self.point(north: 100),
            Self.point(north: 0),
        ]))
        let fix = Self.point(north: 30, east: 85)
        let matched = tracker.advance(latitude: fix.latitude, longitude: fix.longitude, courseDegrees: 160)
        let reading = try #require(matched)

        #expect(reading.isOnTrail, "\(reading.offRouteMeters) m off")
        #expect(reading.offRouteMeters.isApproximatelyEqual(to: 70, absoluteTolerance: 1))
        #expect(reading.distanceAlongRouteMeters.isApproximatelyEqual(to: 15, absoluteTolerance: 1))
    }

    /// 60 m beside the second leg puts the first leg's end 73 m away, inside
    /// the radius too, so the two still tie, and continuity still decides.
    @Test("Two legs on the trail still tie")
    func legsOnTheTrailStillTie() throws {
        var tracker = WatchRouteTracker(Self.straight)
        let start = Self.point(north: 0)
        _ = tracker.advance(latitude: start.latitude, longitude: start.longitude, courseDegrees: Self.north)
        let besideBoth = Self.point(north: 141, east: 60)
        let fix = tracker.advance(latitude: besideBoth.latitude, longitude: besideBoth.longitude)
        let reading = try #require(fix)

        #expect(reading.isOnTrail, "\(reading.offRouteMeters) m off")
        #expect(reading.distanceAlongRouteMeters.isApproximatelyEqual(to: 100, absoluteTolerance: 1))
        #expect(reading.offRouteMeters.isApproximatelyEqual(to: 72.7, absoluteTolerance: 1))
    }
}
