//
//  RouteGeometryProjectionTests.swift
//  OpenHikesDataTests
//
//  `Geodesy`'s arithmetic reached through Core Location coordinates. What it
//  answers, from the far side of the world too, is held by `GeodesyTests`.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

@Suite("Geometry on coordinates")
struct RouteGeometryProjectionTests {
    /// A segment 0.2° long running east across ±180°.
    private static let seamStart = CLLocationCoordinate2D(latitude: 0, longitude: 179.9)
    private static let seamEnd = CLLocationCoordinate2D(latitude: 0, longitude: -179.9)

    /// The leg's ends, and the fix's latitude and longitude, all differ, so two
    /// of them handed on in the wrong order would show here.
    @Test("a coordinate's parts reach the arithmetic in the right order")
    func coordinatesAreHandedOnInOrder() {
        let start = CLLocationCoordinate2D(latitude: 47.55, longitude: 12.9)
        let end = CLLocationCoordinate2D(latitude: 47.551, longitude: 12.902)
        let fix = CLLocationCoordinate2D(latitude: 47.5504, longitude: 12.9014)

        #expect(RouteGeometry.distanceMeters(from: start, to: end)
            .isApproximatelyEqual(to: 186.8003427412154, absoluteTolerance: 1e-6))

        let offset = RouteGeometry.localOffset(from: start, to: end)
        #expect(offset.x.isApproximatelyEqual(to: 150.10147258416472, absoluteTolerance: 1e-6))
        #expect(offset.y.isApproximatelyEqual(to: 111.19508023406387, absoluteTolerance: 1e-6))

        let projection = RouteGeometry.project(fix, onSegmentFrom: start, to: end)
        #expect(projection.fraction.isApproximatelyEqual(to: 0.5936993323563826, absoluteTolerance: 1e-9))
        #expect(projection.offRouteMeters.isApproximatelyEqual(to: 26.804657466322038, absoluteTolerance: 1e-6))
    }

    /// Due west is 270°, never −90°, so a bearing between two points and a
    /// segment's own can be compared directly.
    @Test("a bearing between two points is a compass bearing")
    func bearingBetweenPoints() {
        #expect(RouteGeometry.bearing(from: Self.seamEnd, to: Self.seamStart)
            .isApproximatelyEqual(to: 270, absoluteTolerance: 1e-6))
        #expect(RouteGeometry.bearing(from: Self.seamStart, to: Self.seamEnd)
            .isApproximatelyEqual(to: 90, absoluteTolerance: 1e-6))
    }

    /// What the projection is for: the whole-route search that following a
    /// trail starts from, which must not put a hiker half a world away on it.
    @Test("a trail across the antimeridian does not match a fix at Greenwich")
    func wholeRouteSearchFromGreenwich() throws {
        let profile = RouteProfile(route: [Self.seamStart, Self.seamEnd].map(RouteCoordinate.init))
        let match = try #require(profile.nearestPoint(to: CLLocationCoordinate2D(latitude: 0, longitude: 0)))

        #expect(match.offRouteMeters > RouteProfile.followMatchThresholdMeters)
    }
}
