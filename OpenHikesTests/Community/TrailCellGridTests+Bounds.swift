//
//  TrailCellGridTests+Bounds.swift
//  OpenHikesTests
//
//  How a route's box is measured, which decides both the square a route is
//  filed in and whether the app offers it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

extension TrailCellGridTests {
    /// Meters in one degree of latitude on ``RouteGeometry``'s sphere, and
    /// *not* ``CuratedTrailQuery``'s own 111,320, which is a WGS-84 mean. The
    /// 0.1% between them is 20 m in 20 km, and a test of the day-hike line has
    /// to build the size it names.
    private static let metersPerDegree: Double = earthRadiusMeters * .pi / 180
    private static let earthRadiusMeters = 6_371_008.8

    /// About ten centimeters in degrees, for midpoints that binary fractions
    /// do not land on.
    private static let coordinateTolerance = 0.000001

    /// A square box whose diagonal on the ground is `diagonalMeters`, its
    /// width taken at the southern edge, where
    /// ``TrailCellBounds/spanMeters`` measures it.
    private static func box(
        diagonalMeters: Double,
        at latitude: Double = 47.63,
        longitude: Double = 12.86
    ) -> TrailCellBounds {
        let edge = diagonalMeters / sqrt(2)
        let latitudeSpan = edge / metersPerDegree
        let longitudeSpan = edge / (metersPerDegree * cos(latitude * .pi / 180))
        return TrailCellBounds(
            south: latitude,
            west: longitude,
            north: latitude + latitudeSpan,
            east: longitude + longitudeSpan
        )
    }

    // MARK: - Which routes are day hikes

    /// The two measured figures the ceiling was set between, with a wide
    /// margin on both sides.
    @Test("the widest kept route and the narrowest rejected one both clear the line")
    func theLineIsNotBalancedOnATie() {
        #expect(Self.box(diagonalMeters: 18_900).isDayHike)
        #expect(!Self.box(diagonalMeters: 55_900).isDayHike)
    }

    @Test("a route just inside twenty kilometres is a day hike and one just outside is not")
    func dayHikeLineSitsAtTwentyKilometers() {
        #expect(Self.box(diagonalMeters: 19_900).isDayHike)
        #expect(!Self.box(diagonalMeters: 20_100).isDayHike)
        #expect(CuratedTrailQuery.maximumSpanMeters == 20_000)
    }

    /// The last expectation is the hypotenuse in degrees, which would make
    /// this Norwegian walk too long.
    @Test("a day hike is the same size in Norway as in the Alps")
    func spanIsMeasuredOnTheGroundRatherThanInDegrees() {
        let alpine = Self.box(diagonalMeters: 19_000)
        let nordic = Self.box(diagonalMeters: 19_000, at: 60, longitude: 10.75)

        #expect(alpine.spanMeters.isApproximatelyEqual(to: 19_000, absoluteTolerance: 20))
        #expect(nordic.spanMeters.isApproximatelyEqual(to: 19_000, absoluteTolerance: 20))
        #expect(alpine.isDayHike)
        #expect(nordic.isDayHike)

        let degreeHypotenuse = hypot(
            nordic.north - nordic.south,
            nordic.east - nordic.west
        ) * Self.metersPerDegree
        #expect(degreeHypotenuse > CuratedTrailQuery.maximumSpanMeters)
    }

    @Test("a box with no numbers in it is not a day hike")
    func nonFiniteBoxIsRejected() {
        let box = TrailCellBounds(south: .nan, west: 12.86, north: .nan, east: 13)
        #expect(!box.isDayHike)
    }

    @Test("a curated pin stands in the middle of the route's box")
    func centerIsTheBoxMidpoint() {
        let box = TrailCellBounds(south: 47.5, west: 12.8, north: 47.7, east: 13)
        let center = box.centerCoordinate
        #expect(center.latitude.isApproximatelyEqual(to: 47.6, absoluteTolerance: Self.coordinateTolerance))
        #expect(center.longitude.isApproximatelyEqual(to: 12.9, absoluteTolerance: Self.coordinateTolerance))
    }

    @Test("a route across the date line is pinned on the line, not on zero")
    func centerOfAnAntimeridianBoxStaysOnTheLine() {
        let box = TrailCellBounds(
            south: 66.0,
            west: -179.99,
            north: 66.01,
            east: 179.99
        )
        let center = box.centerCoordinate
        #expect(center.latitude.isApproximatelyEqual(to: 66.005, absoluteTolerance: Self.coordinateTolerance))
        // −180 and 180 are the same meridian.
        #expect(abs(center.longitude).isApproximatelyEqual(to: 180, absoluteTolerance: 0.01))
    }

    @Test("the date line is crossed at its true width, and nothing else is")
    func antimeridianSpanIsTheShortWayRound() {
        let sliver = TrailCellBounds(
            south: 66.0,
            west: -179.99,
            north: 66.01,
            east: 179.99
        )
        #expect(sliver.isDayHike)

        // Half the northern hemisphere in the same shape. The complement is
        // 160°, thousands of kilometers at this latitude.
        let continental = TrailCellBounds(
            south: 66.0,
            west: -100,
            north: 67,
            east: 100
        )
        #expect(!continental.isDayHike)
    }

    /// The short way round may be taken only across the date line.
    @Test("an ordinary box is read exactly as it was before")
    func ordinaryBoxKeepsItsWidth() {
        let box = TrailCellBounds(south: 47.5, west: 12.8, north: 47.7, east: 13)
        #expect(
            box.longitudeSpanDegrees.isApproximatelyEqual(
                to: 0.2,
                absoluteTolerance: Self.coordinateTolerance
            )
        )
    }

    /// The box's middle is west of the line, at −180.1°.
    @Test("a pin's longitude is in range on either side of the date line")
    func aPinIsInRange() {
        let box = TrailCellBounds(south: 66, west: -179.9, north: 66.01, east: 179.7)
        #expect(box.center.longitude.isApproximatelyEqual(to: -180.1, absoluteTolerance: Self.coordinateTolerance))
        #expect(
            box.centerCoordinate.longitude.isApproximatelyEqual(to: 179.9, absoluteTolerance: Self.coordinateTolerance)
        )
    }

    // MARK: - The grid's own great-circle distance

    /// The grid's file cannot use `RouteGeometry`, because the tool that files
    /// the squares compiles it without the app's packages.
    @Test("a box's diagonal is what RouteGeometry's distance makes it", arguments: [
        TrailCellBounds(south: 47.62, west: 12.97, north: 47.628, east: 12.98),
        TrailCellBounds(south: 45, west: 10, north: 49, east: 15),
        TrailCellBounds(south: -17.01, west: -179.99, north: -16.99, east: 179.99),
        TrailCellBounds(south: 69.9, west: 25.1, north: 70.05, east: 25.6),
        TrailCellBounds(south: 0, west: 0, north: 0, east: 0),
    ])
    func theDiagonalIsRouteGeometrys(box: TrailCellBounds) {
        let corner = CLLocationCoordinate2D(latitude: box.south, longitude: box.west)
        let height = RouteGeometry.distanceMeters(
            from: corner,
            to: CLLocationCoordinate2D(latitude: box.north, longitude: box.west)
        )
        let width = RouteGeometry.distanceMeters(
            from: corner,
            to: CLLocationCoordinate2D(latitude: box.south, longitude: box.east)
        )

        #expect(box.spanMeters.isApproximatelyEqual(to: hypot(height, width), absoluteTolerance: 1e-6))
    }
}
