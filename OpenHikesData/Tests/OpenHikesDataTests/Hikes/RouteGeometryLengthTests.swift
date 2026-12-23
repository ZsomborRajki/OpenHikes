//
//  RouteGeometryLengthTests.swift
//  OpenHikesDataTests
//
//  The one length of a line.
//
//  An imported file's distance, a downloaded route's, a drawn leg's and a
//  review section's used to be summed by six private copies of the same loop,
//  and ``CommunityImport`` could only promise in a comment that its sum was
//  ``GPXImport``'s. Now both read ``RouteGeometry/lengthMeters(of:)``, and
//  what it adds up is pinned here, beside the one length of a degree of
//  longitude that every buffer is sized with.
//

import CoreLocation
import Foundation
@testable import OpenHikesData
import RealModule
import Testing

@Suite("Route length")
struct RouteGeometryLengthTests {
    private static let start = CLLocationCoordinate2D(latitude: 47.55, longitude: 12.92)
    private static let middle = CLLocationCoordinate2D(latitude: 47.56, longitude: 12.93)
    private static let end = CLLocationCoordinate2D(latitude: 47.56, longitude: 12.95)

    @Test("a line is as long as its legs, one after another")
    func sumsTheLegs() {
        let legs = RouteGeometry.distanceMeters(from: Self.start, to: Self.middle)
            + RouteGeometry.distanceMeters(from: Self.middle, to: Self.end)

        #expect(RouteGeometry.lengthMeters(of: [Self.start, Self.middle, Self.end]) == legs)
    }

    @Test("a point and nothing at all have no length")
    func needsTwoPoints() {
        #expect(RouteGeometry.lengthMeters(of: []) == 0)
        #expect(RouteGeometry.lengthMeters(of: [Self.start]) == 0)
        #expect([RouteCoordinate]().lengthMeters == 0)
    }

    /// The stored route's spelling is the same sum, less the legs a pause
    /// opened: the ground between where the hiker stopped and where they
    /// started again is not distance (#962) — see ``RouteBoundary``.
    @Test("a stored route measures the same line, less its pauses")
    func storedRouteMatches() {
        let route = [
            RouteCoordinate(latitude: Self.start.latitude, longitude: Self.start.longitude),
            RouteCoordinate(latitude: Self.middle.latitude, longitude: Self.middle.longitude),
            RouteCoordinate(latitude: Self.end.latitude, longitude: Self.end.longitude),
        ]
        var paused = route
        paused[2].boundary = .paused

        #expect(route.lengthMeters == RouteGeometry.lengthMeters(of: [Self.start, Self.middle, Self.end]))
        #expect(paused.lengthMeters == RouteGeometry.lengthMeters(of: [Self.start, Self.middle]))
    }

    /// Every buffer, search box and padded region reads a degree of
    /// longitude from ``RouteGeometry/metersPerDegreeLongitude(atLatitude:)``,
    /// so it has to be the latitude's figure at the equator and shrink by the
    /// cosine away from it, the same north and south.
    @Test("a degree of longitude is a degree of latitude at the equator, and half one at 60°")
    func degreeOfLongitude() {
        let degree = RouteGeometry.metersPerDegreeLatitude

        #expect(RouteGeometry.metersPerDegreeLongitude(atLatitude: 0) == degree)
        #expect(RouteGeometry.metersPerDegreeLongitude(atLatitude: 60)
            .isApproximatelyEqual(to: degree / 2, absoluteTolerance: 1e-6))
        #expect(RouteGeometry.metersPerDegreeLongitude(atLatitude: -60)
            .isApproximatelyEqual(to: degree / 2, absoluteTolerance: 1e-6))
    }
}
