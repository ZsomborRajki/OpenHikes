//
//  TileBoundingBoxTests.swift
//  OpenHikesTests
//
//  The tiles in a route's box. The box keeps a west edge and a span and
//  rebuilds its east edge by adding them, so the case that goes wrong is a
//  route whose east end lies exactly on a column's west edge: a span an ulp
//  short puts that end in the column before, and the column the route ends in
//  is left out. `CircularSpanTests` holds the arc itself.
//
//  Padded, the box is the corridor auto-save keeps tiles in. Too tight and a
//  hike's offline map has holes exactly where the hiker zoomed in; too loose
//  and panning across a country fills the hike's cap with scenery the trail
//  never touches.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile bounding box")
struct TileBoundingBoxTests {
    private static func route(_ longitudes: [Double]) -> [CLLocationCoordinate2D] {
        longitudes.map { CLLocationCoordinate2D(latitude: 40.7, longitude: $0) }
    }

    /// -73.828125 is the west edge of column 302 at zoom 10, where the walk
    /// ends after starting in column 301.
    @Test("a route that ends on a column's west edge keeps that column")
    func eastEndOnAColumnEdge() throws {
        let box = try #require(TileBoundingBox(route: Self.route([-73.8390275, -73.828125])))

        let columns = box.columns(at: 10)
        #expect(columns.first == 301)
        #expect(columns.count == 2)
    }

    /// Each route ends on the west edge of a zoom 10 column, and so of a
    /// column at every deeper zoom: an ordinary walk, a walk across ±180°
    /// that ends on column 1 (-179.6484375), and a walk across Greenwich
    /// that ends on column 513 (0.3515625). Each lost the column it ends in
    /// at zoom 10 and at every deeper one once the start was exact and the
    /// span still 360 less the widest gap.
    @Test("both ends of a route are in its box at every zoom", arguments: [
        [-73.8390275, -73.828125],
        [179.6, -179.6484375],
        [-0.02, 0.3515625],
    ])
    func endsAreInTheBox(longitudes: [Double]) throws {
        let route = Self.route(longitudes)
        let box = try #require(TileBoundingBox(route: route))

        for z in 0...20 {
            let n = 1 << z
            for coordinate in route {
                let x = SlippyTileMath.wrap(SlippyTileMath.tileX(coordinate.longitude, z: z), to: n)
                let y = SlippyTileMath.tileY(coordinate.latitude, z: z)
                #expect(box.contains(z: z, x: x, y: y), "\(coordinate.longitude)° at zoom \(z)")
            }
        }
    }

    @Test("a route with no points has no box")
    func emptyRoute() {
        #expect(TileBoundingBox(route: []) == nil)
    }

    // MARK: Padded, as auto-save has it

    private static let ridge = Fixture.coordinates(Fixture.ridgeRoute)

    private static func corridor(
        along route: [CLLocationCoordinate2D],
        bufferMeters: CLLocationDistance = AutoSaveTileStore.corridorBufferMeters
    ) throws -> TileBoundingBox {
        try #require(TileBoundingBox(route: route)).padded(byMeters: bufferMeters)
    }

    private static func tile(at coordinate: CLLocationCoordinate2D, z: Int) -> (x: Int, y: Int) {
        (SlippyTileMath.tileX(coordinate.longitude, z: z), SlippyTileMath.tileY(coordinate.latitude, z: z))
    }

    private static func contains(_ coordinate: CLLocationCoordinate2D, z: Int, in box: TileBoundingBox) -> Bool {
        let tile = tile(at: coordinate, z: z)
        return box.contains(z: z, x: tile.x, y: tile.y)
    }

    /// The ridge's third point moved by `north` and `east` meters: rough, but
    /// exact enough to sit confidently inside or outside a 1.5 km buffer.
    private static func besideTheRidge(north: Double, east: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: ridge[2].latitude + north / 111_320,
            longitude: ridge[2].longitude + east / (111_320 * cos(ridge[2].latitude * .pi / 180))
        )
    }

    @Test("every tile the trail runs through is in the corridor", arguments: [12, 14, 16, 18])
    func trailTilesIncluded(z: Int) throws {
        let corridor = try Self.corridor(along: Self.ridge)
        for coordinate in Self.ridge {
            #expect(Self.contains(coordinate, z: z, in: corridor))
        }
    }

    /// The buffer is the point: a hiker zooming in beside the trail is still
    /// filling the offline map.
    @Test("tiles just off the trail are still in the corridor", arguments: [
        (800.0, 0.0), (0.0, 800.0), (-800.0, 0.0), (0.0, -800.0), (700.0, 700.0),
    ])
    func bufferIncludesNearbyTiles(north: Double, east: Double) throws {
        let corridor = try Self.corridor(along: Self.ridge)
        #expect(Self.contains(Self.besideTheRidge(north: north, east: east), z: 16, in: corridor))
    }

    @Test("tiles well beyond the buffer are excluded", arguments: [
        (6000.0, 0.0), (0.0, 6000.0), (-6000.0, 0.0), (0.0, -6000.0),
    ])
    func farTilesExcluded(north: Double, east: Double) throws {
        let corridor = try Self.corridor(along: Self.ridge)
        #expect(!Self.contains(Self.besideTheRidge(north: north, east: east), z: 16, in: corridor))
    }

    @Test("a tile on the far side of the world is never in the corridor", arguments: [10, 14, 19])
    func elsewhereExcluded(z: Int) throws {
        let elsewhere = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
        #expect(try !Self.contains(elsewhere, z: z, in: Self.corridor(along: Self.ridge)))
    }

    /// At zoom 14 a tile is about 1.9 km across at this latitude and the
    /// corridor extends 1.5 km past the route, so the tiles beside the route's
    /// own overlap it though their centers are outside.
    @Test("a tile that only clips the corridor is still included")
    func edgeTilesIncluded() throws {
        let z = 14
        let corridor = try Self.corridor(along: Self.ridge)
        let tile = Self.tile(at: Self.ridge[0], z: z)
        #expect(corridor.contains(z: z, x: tile.x - 1, y: tile.y))
        #expect(corridor.contains(z: z, x: tile.x, y: tile.y - 1))
    }

    @Test("a bigger buffer never excludes what a smaller one accepted")
    func bufferIsMonotonic() throws {
        let z = 15
        let tight = try Self.corridor(along: Self.ridge, bufferMeters: 200)
        let wide = try Self.corridor(along: Self.ridge, bufferMeters: 5000)
        let anchor = Self.tile(at: Self.ridge[0], z: z)
        for dx in -6...6 {
            for dy in -6...6 where tight.contains(z: z, x: anchor.x + dx, y: anchor.y + dy) {
                #expect(wide.contains(z: z, x: anchor.x + dx, y: anchor.y + dy))
            }
        }
    }

    /// Read as a plain longitude interval, a trail across ±180° spans the globe
    /// the long way round, and auto-save would take *anywhere* at that latitude
    /// for "near the trail".
    @Test("a trail across the antimeridian keeps its corridor to itself", arguments: [12, 14, 16])
    func antimeridianCorridorStaysLocal(z: Int) throws {
        let corridor = try Self.corridor(along: Fixture.antimeridianRoute)
        for coordinate in Fixture.antimeridianRoute {
            #expect(Self.contains(coordinate, z: z, in: corridor), "the trail's own tiles")
        }
        for longitude in [0.0, 90.0, -90.0, 45.0] {
            let far = CLLocationCoordinate2D(latitude: Fixture.antimeridianRoute[0].latitude, longitude: longitude)
            #expect(!Self.contains(far, z: z, in: corridor), "\(longitude)° is half a world away")
        }
    }

    @Test("the corridor spans both sides of the antimeridian", arguments: [179.97, -179.97])
    func antimeridianCorridorCoversBothSides(longitude: Double) throws {
        let beside = CLLocationCoordinate2D(latitude: Fixture.antimeridianRoute[0].latitude, longitude: longitude)
        #expect(try Self.contains(beside, z: 14, in: Self.corridor(along: Fixture.antimeridianRoute)))
    }
}
