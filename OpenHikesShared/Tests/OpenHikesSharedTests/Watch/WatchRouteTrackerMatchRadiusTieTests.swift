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
//  The capped bar must not carry the window off to a twin: when the window
//  holds nothing on the trail and the whole line's closest leg, outside it,
//  is tied with the window's own, the window's reading stands.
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

    /// Three kilometres north and back, the way back `apart` metres to the
    /// east, a point every hundred metres, with the hiker matched heading
    /// north at the way out's 990th metre.
    private static func trackerOnTheWayOut(apart: Double) -> WatchRouteTracker {
        let out = stride(from: 0.0, through: 3000, by: 100).map { Self.point(north: $0) }
        let back = stride(from: 3000.0, through: 0, by: -100).map { Self.point(north: $0, east: apart) }
        var tracker = WatchRouteTracker(Self.package(out + back))
        let onTheWayOut = Self.point(north: 990)
        _ = tracker.advance(latitude: onTheWayOut.latitude, longitude: onTheWayOut.longitude, courseDegrees: Self.north)
        return tracker
    }

    /// A viewpoint 78 m east of the way out is 73 m from the way back, 4 km
    /// along and outside the window. Tied within the tolerance, the window's
    /// reading stands, off the trail, so the hiker walking on north along the
    /// way out is still read on the way out.
    @Test("A twin outside the window, tied with the window's own leg, does not move the follow")
    func tiedTwinOutsideTheWindowIsNotTaken() throws {
        var tracker = Self.trackerOnTheWayOut(apart: 5)
        let viewpoint = Self.point(north: 1000, east: 78)
        let atTheViewpoint = tracker.advance(
            latitude: viewpoint.latitude,
            longitude: viewpoint.longitude,
            courseDegrees: 90
        )
        let off = try #require(atTheViewpoint)

        #expect(!off.isOnTrail, "\(off.offRouteMeters) m off")
        #expect(off.distanceAlongRouteMeters.isApproximatelyEqual(to: 1000, absoluteTolerance: 1))

        let walkingOn = Self.point(north: 1100, east: 2)
        let onward = tracker.advance(
            latitude: walkingOn.latitude,
            longitude: walkingOn.longitude,
            courseDegrees: Self.north
        )
        let back = try #require(onward)

        #expect(back.isOnTrail)
        #expect(
            back.distanceAlongRouteMeters.isApproximatelyEqual(to: 1100, absoluteTolerance: 1),
            "read at \(back.distanceAlongRouteMeters)"
        )
    }

    /// The legs 30 m apart: 100 m east of the way out is 70 m from the way
    /// back, nearer by more than the tolerance, so the hiker is there.
    @Test("A twin outside the window, nearer by more than the tolerance, is where the hiker is")
    func clearlyNearerTwinIsTaken() throws {
        var tracker = Self.trackerOnTheWayOut(apart: 30)
        let fix = Self.point(north: 1000, east: 100)
        let matched = tracker.advance(latitude: fix.latitude, longitude: fix.longitude, courseDegrees: 90)
        let reading = try #require(matched)

        #expect(reading.isOnTrail, "\(reading.offRouteMeters) m off")
        #expect(reading.offRouteMeters.isApproximatelyEqual(to: 70, absoluteTolerance: 1))
        #expect(reading.distanceAlongRouteMeters.isApproximatelyEqual(to: 5030, absoluteTolerance: 1))
    }
}
