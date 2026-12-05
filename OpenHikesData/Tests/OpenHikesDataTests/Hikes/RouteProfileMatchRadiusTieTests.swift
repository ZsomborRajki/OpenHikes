//
//  RouteProfileMatchRadiusTieTests.swift
//  OpenHikesDataTests
//
//  The tie-break never trades a projection on the trail for one off it
//  (#1971). Every projection within `tieBreakToleranceMeters` of the closest
//  used to compete on course and continuity, so a fix whose closest
//  projection was 69 m off, on the trail, could be answered by one 83 m off
//  that lay nearer the last match, and read as off the trail. While the
//  closest is inside `followMatchThresholdMeters`, only projections inside
//  it compete; off the trail, the tie keeps its whole tolerance.
//
//  The watch's tracker keeps the same rule, in
//  `WatchRouteTrackerMatchRadiusTieTests`, and `WatchFixPolicyParityTests`
//  holds the two bars to one number.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import RealModule
import Testing

@Suite("The route profile's tie-break keeps to the match radius")
struct RouteProfileMatchRadiusTieTests {
    private static let metersPerDegreeLatitude = 111_320.0
    private static let metersPerDegreeLongitude = 111_320.0 * cos(47 * Double.pi / 180)

    private static func point(north: Double, east: Double = 0) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: 47 + north / metersPerDegreeLatitude,
            longitude: 12 + east / metersPerDegreeLongitude
        )
    }

    /// Due north for two hundred metres, a point every hundred: the shape the
    /// Android port's review found the flaw on. A fix beside the second leg
    /// and a little past the middle point projects square onto that leg, and
    /// onto the first leg only at its end, which lies nearer the start.
    private static let straight = RouteProfile(route: [0.0, 100, 200].map { RouteCoordinate(Self.point(north: $0)) })

    /// 69 m beside the second leg, 46 m past the middle point: 83 m from the
    /// first leg's end, inside the tolerance of the 69 m projection.
    private static let besideSecondLeg = Self.point(north: 146, east: 69)

    /// With no reference the tie goes toward the start, and with one at the
    /// start or at the middle point it goes there by continuity: each time
    /// to the first leg's end, past the match radius.
    @Test(
        "a fix with a projection on the trail is not answered off it by continuity",
        arguments: [nil, 0, 100] as [Double?]
    )
    func continuityKeepsToTheRadius(reference: Double?) throws {
        let profile = Self.straight
        let match = try #require(profile.nearestPoint(to: Self.besideSecondLeg, near: reference))

        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters, "\(match.offRouteMeters) m off")
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 69, absoluteTolerance: 1))
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[1] + 46, absoluteTolerance: 1))
    }

    /// West for a hundred metres, then south for a hundred. A hiker heading
    /// south-south-east is going the second leg's way and not the first's,
    /// and stands 85 m from the second and 70 m from the first.
    @Test("a fix with a projection on the trail is not answered off it by the course")
    func courseKeepsToTheRadius() throws {
        let profile = RouteProfile(route: [
            Self.point(north: 100, east: 100),
            Self.point(north: 100),
            Self.point(north: 0),
        ].map { RouteCoordinate($0) })
        let fix = Self.point(north: 30, east: 85)

        let match = try #require(profile.nearestPoint(to: fix, heading: 160))

        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters, "\(match.offRouteMeters) m off")
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 70, absoluteTolerance: 1))
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: 15, absoluteTolerance: 1))
    }

    /// The first leg's end is the stretch preferred, and it is past the
    /// radius while the second leg's projection is inside it, so it is not
    /// tied, and the answer is the plain search's.
    @Test("a preferred stretch off the trail does not win over a projection on it")
    func preferenceKeepsToTheRadius() throws {
        let profile = Self.straight
        let firstLegEnd = profile.distances[1]
        let match = try #require(profile.nearestPoint(to: Self.besideSecondLeg) { $0 <= firstLegEnd + 1 })

        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters, "\(match.offRouteMeters) m off")
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 69, absoluteTolerance: 1))
    }

    /// 60 m beside the second leg puts the first leg's end 73 m away, inside
    /// the radius too, so the two still tie, and continuity still decides.
    @Test("two projections on the trail still tie")
    func projectionsOnTheTrailStillTie() throws {
        let profile = Self.straight
        let match = try #require(profile.nearestPoint(to: Self.point(north: 141, east: 60), near: 0))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[1], absoluteTolerance: 1))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 72.7, absoluteTolerance: 1))
        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters)
    }

    /// 80 m beside the second leg is off the trail, and the first leg's end,
    /// 92 m away, is still within the tolerance of it: continuity keeps a
    /// reading off the trail as steady as it keeps one on it.
    @Test("off the trail the tie keeps its whole tolerance")
    func offTheTrailTheToleranceIsWhole() throws {
        let profile = Self.straight
        let match = try #require(profile.nearestPoint(to: Self.point(north: 146, east: 80), near: 0))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[1], absoluteTolerance: 1))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 92.3, absoluteTolerance: 1))
    }
}
