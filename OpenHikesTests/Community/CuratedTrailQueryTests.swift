//
//  CuratedTrailQueryTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

/// A box drawn too narrow still answers with plausible hikes, so the
/// arithmetic and the queries are asserted and never an answer.
@Suite("Curated trail query")
struct CuratedTrailQueryTests {
    /// Meters in one degree of latitude on ``RouteGeometry``'s sphere, and
    /// *not* ``CuratedTrailQuery``'s own 111,320, which is a WGS-84 mean. The
    /// 0.1% between them is 20 m in 20 km, and a test of the day-hike line has
    /// to build the size it names.
    private static let metersPerDegree: Double = 6_371_008.8 * .pi / 180

    /// About ten centimeters in degrees, for midpoints that binary fractions
    /// do not land on.
    private static let coordinateTolerance = 0.000001

    private static func area(
        latitude: Double = 47.63,
        longitude: Double = 12.86,
        radiusMeters: Double = 10_000
    ) -> CommunitySearchArea {
        CommunitySearchArea(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            radiusMeters: radiusMeters
        )
    }

    /// A square box whose diagonal on the ground is `diagonalMeters`, its
    /// width taken at the southern edge, where
    /// ``CuratedTrailQuery/spanMeters(of:)`` measures it.
    private static func box(
        diagonalMeters: Double,
        at latitude: Double = 47.63,
        longitude: Double = 12.86
    ) -> CuratedTrailQuery.BoundingBox {
        let edge = diagonalMeters / sqrt(2)
        let latitudeSpan = edge / metersPerDegree
        let longitudeSpan = edge / (metersPerDegree * cos(latitude * .pi / 180))
        return CuratedTrailQuery.BoundingBox(
            south: latitude,
            west: longitude,
            north: latitude + latitudeSpan,
            east: longitude + longitudeSpan
        )
    }

    /// The relation ids a geometry query names, parsed back out of it, so that
    /// the test does not restate the implementation's `joined(separator:)`.
    private static func idList(in query: String?) -> [String] {
        guard let query,
              let start = query.range(of: "rel(id:"),
              let end = query.range(of: ")", range: start.upperBound..<query.endIndex)
        else { return [] }
        return query[start.upperBound..<end.lowerBound]
            .split(separator: ",")
            .map(String.init)
    }

    // MARK: - Which areas are worth asking about

    @Test("an area wider than the ceiling is not asked about at all")
    func continentalAreaHasNoBox() {
        #expect(CuratedTrailQuery.circumscribingBox(
            for: Self.area(radiusMeters: CuratedTrailQuery.maximumRadiusMeters + 1)
        ) == nil)
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(radiusMeters: 150_000)) == nil)
        // Inclusive: the constant is the widest search that is asked.
        #expect(CuratedTrailQuery.circumscribingBox(
            for: Self.area(radiusMeters: CuratedTrailQuery.maximumRadiusMeters)
        ) != nil)
    }

    /// Overpass does not reject a point or a box turned inside out. It answers
    /// with nothing.
    @Test("an area with no width is not a question")
    func emptyAreaHasNoBox() {
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(radiusMeters: 0)) == nil)
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(radiusMeters: -1)) == nil)
    }

    @Test("near the poles there is no box to draw")
    func polarAreaHasNoBox() {
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(latitude: 89.5)) == nil)
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(latitude: -89.5)) == nil)
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(latitude: 89)) == nil)
        // Svalbard is still a place somebody walks.
        #expect(CuratedTrailQuery.circumscribingBox(for: Self.area(latitude: 78)) != nil)
    }

    /// A box inside the circle would leave out routes the hiker sees on the
    /// map.
    @Test("the box circumscribes the search circle rather than fitting inside it")
    func boxCircumscribesTheCircle() {
        let area = Self.area()
        guard let box = CuratedTrailQuery.circumscribingBox(for: area) else {
            Issue.record("a ten-kilometre search is well inside the ceiling")
            return
        }
        let edgeTolerance = area.radiusMeters / 100

        let northEdge = RouteGeometry.distanceMeters(
            from: area.coordinate,
            to: CLLocationCoordinate2D(latitude: box.north, longitude: area.longitude)
        )
        let eastEdge = RouteGeometry.distanceMeters(
            from: area.coordinate,
            to: CLLocationCoordinate2D(latitude: area.latitude, longitude: box.east)
        )
        #expect(northEdge.isApproximatelyEqual(to: area.radiusMeters, absoluteTolerance: edgeTolerance))
        #expect(eastEdge.isApproximatelyEqual(to: area.radiusMeters, absoluteTolerance: edgeTolerance))

        // An inscribed box would put this corner at exactly the radius.
        let corner = RouteGeometry.distanceMeters(
            from: area.coordinate,
            to: CLLocationCoordinate2D(latitude: box.north, longitude: box.east)
        )
        #expect(corner > area.radiusMeters)
        #expect(corner.isApproximatelyEqual(to: area.radiusMeters * sqrt(2), absoluteTolerance: area.radiusMeters / 50))
    }

    @Test("the same radius is a wider box in longitude the further north it is")
    func longitudeSpanWidensWithLatitude() {
        guard let equator = CuratedTrailQuery.circumscribingBox(for: Self.area(latitude: 0, longitude: 0)),
              let nordic = CuratedTrailQuery.circumscribingBox(for: Self.area(latitude: 60, longitude: 0))
        else {
            Issue.record("both of these are ordinary ten-kilometre searches")
            return
        }

        // A degree north is a degree north anywhere.
        let equatorHeight = equator.north - equator.south
        let nordicHeight = nordic.north - nordic.south
        #expect(nordicHeight.isApproximatelyEqual(to: equatorHeight, absoluteTolerance: equatorHeight / 10_000))

        let equatorWidth = equator.east - equator.west
        let nordicWidth = nordic.east - nordic.west
        #expect(nordicWidth > equatorWidth)
        // cos 60° is exactly a half.
        #expect(nordicWidth.isApproximatelyEqual(to: 2 * equatorWidth, absoluteTolerance: equatorWidth / 100))
    }

    // MARK: - Which routes are day hikes

    /// The two measured figures the ceiling was set between, with a wide
    /// margin on both sides.
    @Test("the widest kept route and the narrowest rejected one both clear the line")
    func theLineIsNotBalancedOnATie() {
        #expect(CuratedTrailQuery.isDayHike(box: Self.box(diagonalMeters: 18_900)))
        #expect(!CuratedTrailQuery.isDayHike(box: Self.box(diagonalMeters: 55_900)))
    }

    @Test("a route just inside twenty kilometres is a day hike and one just outside is not")
    func dayHikeLineSitsAtTwentyKilometers() {
        #expect(CuratedTrailQuery.isDayHike(box: Self.box(diagonalMeters: 19_900)))
        #expect(!CuratedTrailQuery.isDayHike(box: Self.box(diagonalMeters: 20_100)))
        #expect(CuratedTrailQuery.maximumSpanMeters == 20_000)
    }

    /// The last expectation is the hypotenuse in degrees, which would make
    /// this Norwegian walk too long.
    @Test("a day hike is the same size in Norway as in the Alps")
    func spanIsMeasuredOnTheGroundRatherThanInDegrees() {
        let alpine = Self.box(diagonalMeters: 19_000)
        let nordic = Self.box(diagonalMeters: 19_000, at: 60, longitude: 10.75)

        #expect(CuratedTrailQuery.spanMeters(of: alpine).isApproximatelyEqual(to: 19_000, absoluteTolerance: 20))
        #expect(CuratedTrailQuery.spanMeters(of: nordic).isApproximatelyEqual(to: 19_000, absoluteTolerance: 20))
        #expect(CuratedTrailQuery.isDayHike(box: alpine))
        #expect(CuratedTrailQuery.isDayHike(box: nordic))

        let degreeHypotenuse = hypot(
            nordic.north - nordic.south,
            nordic.east - nordic.west
        ) * Self.metersPerDegree
        #expect(degreeHypotenuse > CuratedTrailQuery.maximumSpanMeters)
    }

    @Test("a box with no numbers in it is not a day hike")
    func nonFiniteBoxIsRejected() {
        let box = CuratedTrailQuery.BoundingBox(south: .nan, west: 12.86, north: .nan, east: 13)
        #expect(!CuratedTrailQuery.isDayHike(box: box))
    }

    @Test("a curated pin stands in the middle of the route's box")
    func centerIsTheBoxMidpoint() {
        let box = CuratedTrailQuery.BoundingBox(south: 47.5, west: 12.8, north: 47.7, east: 13)
        let center = CuratedTrailQuery.center(of: box)
        #expect(center.latitude.isApproximatelyEqual(to: 47.6, absoluteTolerance: Self.coordinateTolerance))
        #expect(center.longitude.isApproximatelyEqual(to: 12.9, absoluteTolerance: Self.coordinateTolerance))
    }

    @Test("a route across the date line is pinned on the line, not on zero")
    func centerOfAnAntimeridianBoxStaysOnTheLine() {
        let box = CuratedTrailQuery.BoundingBox(
            south: 66.0,
            west: -179.99,
            north: 66.01,
            east: 179.99
        )
        let center = CuratedTrailQuery.center(of: box)
        #expect(center.latitude.isApproximatelyEqual(to: 66.005, absoluteTolerance: Self.coordinateTolerance))
        // −180 and 180 are the same meridian.
        #expect(abs(center.longitude).isApproximatelyEqual(to: 180, absoluteTolerance: 0.01))
    }

    @Test("the date line is crossed at its true width, and nothing else is")
    func antimeridianSpanIsTheShortWayRound() {
        let sliver = CuratedTrailQuery.BoundingBox(
            south: 66.0,
            west: -179.99,
            north: 66.01,
            east: 179.99
        )
        #expect(CuratedTrailQuery.isDayHike(box: sliver))

        // Half the northern hemisphere in the same shape. The complement is
        // 160°, thousands of kilometers at this latitude.
        let continental = CuratedTrailQuery.BoundingBox(
            south: 66.0,
            west: -100,
            north: 67,
            east: 100
        )
        #expect(!CuratedTrailQuery.isDayHike(box: continental))
    }

    /// The short way round may be taken only across the date line.
    @Test("an ordinary box is read exactly as it was before")
    func ordinaryBoxKeepsItsWidth() {
        let box = CuratedTrailQuery.BoundingBox(south: 47.5, west: 12.8, north: 47.7, east: 13)
        #expect(
            CuratedTrailQuery.longitudeSpanDegrees(of: box).isApproximatelyEqual(
                to: 0.2,
                absoluteTolerance: Self.coordinateTolerance
            )
        )
    }

    // MARK: - The two queries

    /// Over this box `out geom` measured 7.0 MB, and `out tags bb` 43.7 KB.
    @Test("the listing pass asks for tags and a box, never for geometry")
    func listingQueryIsTheCheapPass() throws {
        let query = try #require(CuratedTrailQuery.listingQuery(
            in: [CuratedTrailQuery.BoundingBox(south: 47, west: 12, north: 48, east: 13)]
        ))
        #expect(query.contains("out tags bb"))
        #expect(!query.contains("out geom"))
        #expect(!query.contains("center"))
        #expect(query.contains("[\"route\"=\"hiking\"]"))
        #expect(query.contains("[\"name\"]"))
    }

    /// In any other order Overpass does not fail. It answers about another
    /// part of the world.
    @Test("the bounding box reaches Overpass in south, west, north, east order")
    func listingQuerySpellsTheBoxInOverpassOrder() throws {
        let query = try #require(CuratedTrailQuery.listingQuery(
            in: [CuratedTrailQuery.BoundingBox(south: 47, west: 12, north: 48, east: 13)]
        ))
        #expect(query.contains("(47.0,12.0,48.0,13.0)"))
    }

    // MARK: - The date line

    /// At 60°N a 40 km radius is 0.72° of longitude.
    @Test("a search crossing the date line eastwards asks about both sides")
    func eastwardCrossingSplitsIntoTwoBoxes() throws {
        let boxes = CuratedTrailQuery.searchBoxes(
            for: Self.area(latitude: 60, longitude: 179.8, radiusMeters: 40_000)
        )

        #expect(boxes.count == 2)
        let east = try #require(boxes.first)
        let west = try #require(boxes.last)
        #expect(east.west > 179 && east.east == 180)
        #expect(west.west == -180 && west.east < -179)
        // Together the two spans are the one the circle covers.
        let span = (east.east - east.west) + (west.east - west.west)
        let whole = try #require(CuratedTrailQuery.circumscribingBox(
            for: Self.area(latitude: 60, longitude: 179.8, radiusMeters: 40_000)
        ))
        #expect(span.isApproximatelyEqual(to: whole.east - whole.west, absoluteTolerance: 1e-9))
    }

    @Test("a search crossing the date line westwards asks about both sides")
    func westwardCrossingSplitsIntoTwoBoxes() throws {
        let boxes = CuratedTrailQuery.searchBoxes(
            for: Self.area(latitude: 60, longitude: -179.8, radiusMeters: 40_000)
        )

        #expect(boxes.count == 2)
        let east = try #require(boxes.first)
        let west = try #require(boxes.last)
        #expect(east.west > 179 && east.east == 180)
        #expect(west.west == -180 && west.east < -179)
    }

    @Test("an ordinary search is still one box")
    func anOrdinarySearchIsOneBox() {
        #expect(CuratedTrailQuery.searchBoxes(for: Self.area()).count == 1)
        #expect(CuratedTrailQuery.searchBoxes(
            for: Self.area(radiusMeters: CuratedTrailQuery.maximumRadiusMeters * 2)
        ).isEmpty)
    }

    @Test("a longitude that has wrapped round the world is brought back")
    func awrappedLongitudeIsNormalized() throws {
        let wrapped = try #require(CuratedTrailQuery.circumscribingBox(
            for: Self.area(latitude: 47.63, longitude: 12.98 + 360)
        ))
        let plain = try #require(CuratedTrailQuery.circumscribingBox(
            for: Self.area(latitude: 47.63, longitude: 12.98)
        ))

        #expect(wrapped.west.isApproximatelyEqual(to: plain.west, absoluteTolerance: 1e-9))
        #expect(wrapped.east.isApproximatelyEqual(to: plain.east, absoluteTolerance: 1e-9))
    }

    @Test("both sides of the date line go in one query")
    func bothSidesShareOneQuery() throws {
        let boxes = CuratedTrailQuery.searchBoxes(
            for: Self.area(latitude: 60, longitude: 179.8, radiusMeters: 40_000)
        )
        let query = try #require(CuratedTrailQuery.listingQuery(in: boxes))

        #expect(query.components(separatedBy: "out tags bb").count == 2, "one output statement")
        #expect(query.components(separatedBy: #"["route"="hiking"]"#).count == 3, "two filters")
        for box in boxes {
            #expect(query.contains(box.overpassLiteral))
        }
    }

    @Test("no box is no query at all")
    func noBoxesIsNoQuery() {
        #expect(CuratedTrailQuery.listingQuery(in: []) == nil)
    }

    @Test("nothing to ask about is no request at all")
    func emptyGeometryQueryIsNil() {
        #expect(CuratedTrailQuery.geometryQuery(ids: []) == nil)
    }

    /// In the order given, because the list arrives nearest first.
    @Test("the geometry pass names its relations by id, in the order it was given")
    func geometryQueryJoinsIDs() {
        guard let query = CuratedTrailQuery.geometryQuery(ids: [12, 7, 9]) else {
            Issue.record("three relations to fetch is a request")
            return
        }
        #expect(query.contains("out geom"))
        #expect(Self.idList(in: query) == ["12", "7", "9"])
    }

    @Test("a search with more routes than the batch asks for only the batch")
    func geometryQueryIsCapped() {
        let limit = CuratedTrailQuery.geometryBatchLimit
        let query = CuratedTrailQuery.geometryQuery(ids: (1...(limit + 10)).map(Int64.init))
        let ids = Self.idList(in: query)

        #expect(ids.count == limit)
        #expect(ids.first == "1")
        #expect(ids.last == String(limit))
        #expect(!ids.contains(String(limit + 1)))
    }

    // MARK: - How the two ceilings relate

    /// The map's ceiling follows this one. Were it wider, a search between the
    /// two would get no trails and no reason why.
    @Test("the map's ceiling is the curated one")
    func theTwoCeilingsAreOne() {
        #expect(CommunityQueryPolicy.maximumRadiusMeters == CuratedTrailQuery.maximumRadiusMeters)
        // A map zoomed right in is clamped up to this floor.
        #expect(CommunityQueryPolicy.minimumRadiusMeters <= CuratedTrailQuery.maximumRadiusMeters)
    }

    /// Between the two the squares answer or the search fails: see
    /// `CuratedTrailSourceTests+Cells`. Above the app's own ceiling Overpass's
    /// would offer nothing, and below the smallest search it would never be
    /// asked.
    @Test("Overpass is asked about less than the app searches, and no less than its smallest search")
    func overpassCeilingIsInsideTheApps() {
        #expect(CuratedTrailQuery.maximumOverpassRadiusMeters < CuratedTrailQuery.maximumRadiusMeters)
        #expect(CommunityQueryPolicy.minimumRadiusMeters <= CuratedTrailQuery.maximumOverpassRadiusMeters)
    }
}
