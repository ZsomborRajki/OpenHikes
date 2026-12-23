//
//  RouteProfileMatchRadiusTieTests.swift
//  OpenHikesDataTests
//
//  The tie-break never trades a projection on the trail for one off it, by the
//  radius the caller judges by: the follow's 75 m, the photo matcher's 100 m.
//  The rules are argued on `RouteProfile.tieBreakBar` and
//  `RouteProfile.keepsWindowReading`, and the watch's tracker is held to them
//  in `WatchRouteTrackerMatchRadiusTieTests`.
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

    /// Due north for two hundred metres, a point every hundred. A fix beside
    /// the second leg and a little past the middle point projects square onto
    /// that leg, and onto the first leg only at its end, which lies nearer the
    /// start.
    private static let straight = RouteProfile(route: [0.0, 100, 200].map { RouteCoordinate(Self.point(north: $0)) })

    /// 69 m beside the second leg, 46 m past the middle point: 83 m from the
    /// first leg's end, inside the tolerance of the 69 m projection.
    private static let besideSecondLeg = Self.point(north: 146, east: 69)

    /// `LibraryPhotoMatcher.maximumOffRouteMeters`, in the app.
    private static let photoRadius = 100.0

    /// With no reference the tie goes toward the start, and with one at the
    /// start or at the middle point it goes there by continuity: each time to
    /// the first leg's end, past the match radius.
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
    /// south-south-east is going the second leg's way and not the first's, and
    /// stands 85 m from the second and 70 m from the first.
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

    /// The first leg's end is the stretch preferred, and it is past the radius
    /// while the second leg's projection is inside it, so the two are not tied.
    @Test("a preferred stretch off the trail does not win over a projection on it")
    func preferenceKeepsToTheRadius() throws {
        let profile = Self.straight
        let firstLegEnd = profile.distances[1]
        let match = try #require(profile.nearestPoint(
            to: Self.besideSecondLeg,
            matchRadius: RouteProfile.followMatchThresholdMeters
        ) { $0 <= firstLegEnd + 1 })

        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters, "\(match.offRouteMeters) m off")
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 69, absoluteTolerance: 1))
    }

    /// The first leg's end, 83 m off, is inside this caller's radius, so it is
    /// tied with the 69 m projection and the preference takes it.
    @Test("a preferred stretch inside the caller's wider radius still wins the tie")
    func preferenceKeepsToTheCallersRadius() throws {
        let profile = Self.straight
        let firstLegEnd = profile.distances[1]
        let match = try #require(profile.nearestPoint(
            to: Self.besideSecondLeg,
            matchRadius: Self.photoRadius
        ) { $0 <= firstLegEnd + 1 })

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: firstLegEnd, absoluteTolerance: 1))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 83, absoluteTolerance: 1))
    }

    /// 85 m beside the second leg, inside the caller's 100 m, and 102 m from
    /// the first leg's end, which lies nearer the start and within the
    /// tolerance of 85.
    @Test("with nothing preferred the tie still keeps to the caller's radius")
    func plainTieKeepsToTheCallersRadius() throws {
        let profile = Self.straight
        let match = try #require(profile.nearestPoint(
            to: Self.point(north: 156.4, east: 85),
            matchRadius: Self.photoRadius
        ) { _ in false })

        #expect(match.offRouteMeters <= Self.photoRadius, "\(match.offRouteMeters) m off")
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 85, absoluteTolerance: 1))
        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[1] + 56.4, absoluteTolerance: 1))
    }

    /// 60 m beside the second leg puts the first leg's end 73 m away, inside
    /// the radius too.
    @Test("two projections on the trail still tie")
    func projectionsOnTheTrailStillTie() throws {
        let profile = Self.straight
        let match = try #require(profile.nearestPoint(to: Self.point(north: 141, east: 60), near: 0))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[1], absoluteTolerance: 1))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 72.7, absoluteTolerance: 1))
        #expect(match.offRouteMeters <= RouteProfile.followMatchThresholdMeters)
    }

    /// 80 m beside the second leg is off the trail, and the first leg's end,
    /// 92 m away, is still within the tolerance of it.
    @Test("off the trail the tie keeps its whole tolerance")
    func offTheTrailTheToleranceIsWhole() throws {
        let profile = Self.straight
        let match = try #require(profile.nearestPoint(to: Self.point(north: 146, east: 80), near: 0))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(to: profile.distances[1], absoluteTolerance: 1))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 92.3, absoluteTolerance: 1))
    }

    /// Three kilometres north and back, the way back `apart` metres to the
    /// east, a point every hundred metres.
    private static func outAndBack(apart: Double) -> RouteProfile {
        let out = stride(from: 0.0, through: 3000, by: 100).map { Self.point(north: $0) }
        let back = stride(from: 3000.0, through: 0, by: -100).map { Self.point(north: $0, east: apart) }
        return RouteProfile(route: (out + back).map { RouteCoordinate($0) })
    }

    /// The points a kilometre north on the way out and on the way back.
    private static let wayOutAtOneKilometer = 10
    private static let wayBackAtOneKilometer = 51

    /// How the three follows ask, from an anchor at the way out's first
    /// kilometre, for a hiker heading east, across both legs.
    enum Ask: String, CaseIterable, Sendable {
        case continuity = "by continuity"
        case courseOpinion = "for the course's second opinion"
        case headingFirst = "heading first, as the background feed does"

        func match(
            _ fix: CLLocationCoordinate2D,
            on profile: RouteProfile
        ) -> (distanceAlongRoute: Double, offRouteMeters: Double, coordinate: CLLocationCoordinate2D)? {
            switch self {
            case .continuity:
                profile.nearestPoint(to: fix, near: 1000)
            case .courseOpinion:
                profile.nearestPoint(to: fix, near: 1000, heading: 90, headingOverridesReference: true)
            case .headingFirst:
                profile.nearestPointHeadingFirst(to: fix, near: 1000, heading: 90)
            }
        }
    }

    /// A viewpoint 78 m east of the way out is 73 m from the way back, 4 km
    /// along and outside the window, where nothing is on the trail. The two are
    /// a tie, so the window's reading stands: the way back would take the
    /// window with it for the rest of the walk.
    @Test(
        "a twin outside the window, tied with the window's own leg, does not move the follow",
        arguments: Ask.allCases
    )
    func tiedTwinOutsideTheWindowIsNotTaken(ask: Ask) throws {
        let profile = Self.outAndBack(apart: 5)
        let match = try #require(ask.match(Self.point(north: 1000, east: 78), on: profile))
        let wayOut = profile.distances[Self.wayOutAtOneKilometer]

        #expect(
            match.distanceAlongRoute.isApproximatelyEqual(to: wayOut, absoluteTolerance: 1),
            "moved to \(match.distanceAlongRoute)"
        )
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 78, absoluteTolerance: 1))
    }

    /// The legs 30 m apart: 100 m east of the way out is 70 m from the way
    /// back, nearer by more than the tolerance.
    @Test("a twin outside the window, nearer by more than the tolerance, is where the hiker is")
    func clearlyNearerTwinIsTaken() throws {
        let profile = Self.outAndBack(apart: 30)
        let match = try #require(profile.nearestPoint(to: Self.point(north: 1000, east: 100), near: 1000))

        #expect(match.distanceAlongRoute.isApproximatelyEqual(
            to: profile.distances[Self.wayBackAtOneKilometer],
            absoluteTolerance: 1
        ))
        #expect(match.offRouteMeters.isApproximatelyEqual(to: 70, absoluteTolerance: 1))
    }
}
