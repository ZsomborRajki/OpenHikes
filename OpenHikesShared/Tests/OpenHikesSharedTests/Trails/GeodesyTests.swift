//
//  GeodesyTests.swift
//  OpenHikesSharedTests
//
//  The one copy of the distance and projection arithmetic. Every distance the
//  app shows or has saved comes from it, so a few of its answers are written
//  out here: a changed radius would move them all by a fraction of a percent.
//

import Foundation
import OpenHikesShared
import RealModule
import Testing

@Suite("Geodesy")
struct GeodesyTests {
    /// A leg, a fix beside it, and what they measure.
    struct Leg: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let start: (latitude: Double, longitude: Double)
        let end: (latitude: Double, longitude: Double)
        let fix: (latitude: Double, longitude: Double)

        let distance: Double
        let offset: (x: Double, y: Double)
        let fraction: Double
        let offRoute: Double
        let run: (dx: Double, dy: Double)
        let bearing: Double
    }

    static let legs = [
        Leg(
            testDescription: "a short alpine leg",
            start: (47.55, 12.9),
            end: (47.551, 12.902),
            fix: (47.5504, 12.9014),
            distance: 186.8003427412154,
            offset: (150.10147258416472, 111.19508023406387),
            fraction: 0.5936993323563826,
            offRoute: 26.804657466322038,
            run: (150.1003269863472, 111.19508023406385),
            bearing: 53.468765513911414
        ),
        Leg(
            testDescription: "a far-northern leg, walked back to the south-west",
            start: (78.23, 15.7),
            end: (78.22, 15.63),
            fix: (78.228, 15.65),
            distance: 1938.9315083637453,
            offset: (-1587.737238102907, -1111.950802335898),
            fraction: 0.5450870195533541,
            offRoute: 468.43799637979686,
            run: (-1588.0032252796925, -1111.950802335898),
            bearing: 234.99954065331852
        ),
        Leg(
            testDescription: "a leg across the antimeridian, seen from Greenwich",
            start: (-17.7, 179.95),
            end: (-17.71, -179.95),
            fix: (-17.704, 0.01),
            distance: 10_651.033739393311,
            offset: (10_593.126984341292, -1111.9508023355029),
            fraction: 0,
            offRoute: 19_060_847.964920722,
            run: (10_592.890941284597, -1111.9508023355029),
            bearing: 95.99247327866972
        ),
        Leg(
            testDescription: "a leg of no length, as two points at one place are",
            start: (47.55, 12.9),
            end: (47.55, 12.9),
            fix: (47.551, 12.901),
            distance: 0,
            offset: (0, 0),
            fraction: 0,
            offRoute: 134.15194349082503,
            run: (0, 0),
            bearing: 0
        ),
    ]

    /// To a micrometer, which leaves room for another system's `sin` to round
    /// its last bit differently.
    private static let tolerance = 1e-6

    @Test("a leg measures what it always has", arguments: legs)
    func measuresTheLeg(leg: Leg) {
        let distance = Geodesy.distanceMeters(
            fromLatitude: leg.start.latitude,
            longitude: leg.start.longitude,
            toLatitude: leg.end.latitude,
            longitude: leg.end.longitude
        )
        #expect(distance.isApproximatelyEqual(to: leg.distance, absoluteTolerance: Self.tolerance))

        let offset = Geodesy.localOffset(
            fromLatitude: leg.start.latitude,
            longitude: leg.start.longitude,
            toLatitude: leg.end.latitude,
            longitude: leg.end.longitude
        )
        #expect(offset.x.isApproximatelyEqual(to: leg.offset.x, absoluteTolerance: Self.tolerance))
        #expect(offset.y.isApproximatelyEqual(to: leg.offset.y, absoluteTolerance: Self.tolerance))
    }

    @Test("a fix falls on a leg where it always has", arguments: legs)
    func projectsTheFix(leg: Leg) {
        let projection = Geodesy.project(
            latitude: leg.fix.latitude,
            longitude: leg.fix.longitude,
            onSegmentFromLatitude: leg.start.latitude,
            longitude: leg.start.longitude,
            toLatitude: leg.end.latitude,
            longitude: leg.end.longitude
        )
        #expect(projection.fraction.isApproximatelyEqual(to: leg.fraction, absoluteTolerance: 1e-9))
        #expect(projection.offRouteMeters.isApproximatelyEqual(to: leg.offRoute, absoluteTolerance: Self.tolerance))
        #expect(projection.dx.isApproximatelyEqual(to: leg.run.dx, absoluteTolerance: Self.tolerance))
        #expect(projection.dy.isApproximatelyEqual(to: leg.run.dy, absoluteTolerance: Self.tolerance))
        #expect(projection.bearingDegrees.isApproximatelyEqual(to: leg.bearing, absoluteTolerance: 1e-9))
    }

    /// 0 m would count a broken coordinate as one the hiker is standing on.
    @Test("a coordinate that is not a number is at no distance, not at 0 m", arguments: [Double.nan, .infinity])
    func notANumberIsPassedOn(broken: Double) {
        let badLatitude = Geodesy.distanceMeters(
            fromLatitude: 47.55,
            longitude: 12.9,
            toLatitude: broken,
            longitude: 12.9
        )
        #expect(badLatitude.isNaN)

        let badLongitude = Geodesy.distanceMeters(
            fromLatitude: 47.55,
            longitude: broken,
            toLatitude: 47.55,
            longitude: 12.9
        )
        #expect(badLongitude.isNaN)
    }

    @Test("a bearing is a compass bearing, in 0..<360")
    func bearingsAreCompassBearings() {
        #expect(Geodesy.bearing(east: 0, north: 1) == 0)
        #expect(Geodesy.bearing(east: 1, north: 0) == 90)
        #expect(Geodesy.bearing(east: 0, north: -1) == 180)
        #expect(Geodesy.bearing(east: -1, north: 0) == 270)
        #expect(Geodesy.bearing(east: 0, north: 0) == 0)
        // A hair west of north: 360 less its angle rounds to 360.
        #expect(Geodesy.bearing(east: -1e-20, north: 1) == 0)
    }

    @Test("two bearings either side of north are close")
    func bearingDifferenceGoesTheShortWay() {
        #expect(Geodesy.bearingDifference(350, 10) == 20)
        #expect(Geodesy.bearingDifference(10, 350) == 20)
        #expect(Geodesy.bearingDifference(90, 270) == 180)
    }

    // MARK: From the far side of the world

    /// Further than a quarter of the way round: no threshold anything
    /// compares an offset with comes near it, and every fixture below is
    /// about half the world from its segment.
    private static let farMeters = 10_000_000.0

    /// A segment 0.2° long across ±180°, on the equator, running east or west.
    private static func seamProjection(
        fromLongitude longitude: Double,
        runningWest: Bool = false
    ) -> Geodesy.SegmentProjection {
        Geodesy.project(
            latitude: 0,
            longitude: longitude,
            onSegmentFromLatitude: 0,
            longitude: runningWest ? -179.9 : 179.9,
            toLatitude: 0,
            longitude: runningWest ? 179.9 : -179.9
        )
    }

    @Test("a segment across the antimeridian is still under a fix at the seam")
    func seamSegmentNearTheSeam() {
        let projection = Self.seamProjection(fromLongitude: 180)

        #expect(projection.offRouteMeters.isApproximatelyEqual(to: 0, absoluteTolerance: 0.01))
        #expect(projection.fraction.isApproximatelyEqual(to: 0.5, absoluteTolerance: 1e-6))
    }

    @Test("a segment across the antimeridian is half a world from a fix at Greenwich")
    func seamSegmentFromGreenwich() {
        #expect(Self.seamProjection(fromLongitude: 0).offRouteMeters > Self.farMeters)
    }

    /// Any segment straddles the meridian opposite a fix somewhere. This one
    /// sits off the equator, and the fix is off the antimeridian, so neither is
    /// a special value.
    @Test("an ordinary segment is half a world from a fix near its opposite meridian")
    func ordinarySegmentFromItsOppositeMeridian() {
        let projection = Geodesy.project(
            latitude: 10,
            longitude: -179.97,
            onSegmentFromLatitude: 10,
            longitude: 0,
            toLatitude: 10,
            longitude: 0.1
        )

        #expect(projection.offRouteMeters > Self.farMeters)
    }

    /// The tie-breaks read the bearing as the way the trail runs. Wrapped end
    /// by end, a segment seen from the far side pointed the long way round.
    @Test("a segment runs its short way wherever it is seen from", arguments: [180.0, 0])
    func directionIsTheShortWay(longitude: Double) {
        let east = Self.seamProjection(fromLongitude: longitude)
        #expect(east.bearingDegrees.isApproximatelyEqual(to: 90, absoluteTolerance: 1e-6))
        #expect(east.dx > 0)
        #expect(east.dx < 25_000)

        let west = Self.seamProjection(fromLongitude: longitude, runningWest: true)
        #expect(west.bearingDegrees.isApproximatelyEqual(to: 270, absoluteTolerance: 1e-6))
    }
}
