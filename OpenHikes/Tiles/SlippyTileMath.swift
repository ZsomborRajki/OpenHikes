//
//  SlippyTileMath.swift
//  OpenHikes
//
//  Shared slippy-map tile math: coordinates to tile indexes and back, the
//  ground a tile covers, and the zoom a map's scale stands for. The projection
//  itself is `Mercator` in OpenHikesShared, which the widget uses too.
//

import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared

/// `nonisolated`: used by main-actor UI code and by tile loading off it.
nonisolated enum SlippyTileMath {
    /// Slippy-map tile column for a longitude at zoom `z`.
    static func tileX(_ lon: Double, z: Int) -> Int {
        Int(floor(Mercator.unitX(longitude: lon) * Double(1 << z)))
    }

    /// Slippy-map tile row for a latitude at zoom `z`.
    static func tileY(_ lat: Double, z: Int) -> Int {
        Int(floor(Mercator.unitY(latitude: lat) * Double(1 << z)))
    }

    static func clamp(_ value: Int, to n: Int) -> Int { value.clamped(to: 0...(n - 1)) }

    /// Wraps a tile column into `[0, n)`. MapKit can hand out columns outside
    /// it as the map is panned around the world. Rows don't wrap, so `clamp`
    /// those.
    static func wrap(_ value: Int, to n: Int) -> Int { ((value % n) + n) % n }

    /// West-edge longitude of tile column `x` at zoom `z`.
    static func lon(x: Int, z: Int) -> Double {
        Mercator.longitude(unitX: Double(x) / Double(1 << z))
    }

    /// North-edge latitude of tile row `y` at zoom `z`.
    static func lat(y: Int, z: Int) -> Double {
        Mercator.latitude(unitY: Double(y) / Double(1 << z))
    }

    /// The middle of tile `z/x/y`, taken in unit-Mercator space so it is the
    /// tile's own middle rather than the midpoint of its corner latitudes.
    static func center(z: Int, x: Int, y: Int) -> CLLocationCoordinate2D {
        let rect = unitRect(z: z, x: x, y: y)
        return CLLocationCoordinate2D(
            latitude: Mercator.latitude(unitY: rect.originY + rect.side / 2),
            longitude: Mercator.longitude(unitX: rect.originX + rect.side / 2)
        )
    }

    /// The ground tile `z/x/y` covers, as a fraction of the world: its
    /// north-west corner and its side. A column off the grid is not wrapped,
    /// which is where a rect across the antimeridian wants it.
    static func unitRect(z: Int, x: Int, y: Int) -> (originX: Double, originY: Double, side: Double) {
        let side = 1 / Double(1 << z)
        return (Double(x) * side, Double(y) * side, side)
    }

    /// The ground tile `z/x/y` covers, in map points.
    static func mapRect(z: Int, x: Int, y: Int) -> MKMapRect {
        let rect = unitRect(z: z, x: x, y: y)
        let world = MKMapSize.world.width
        let side = rect.side * world
        return MKMapRect(x: rect.originX * world, y: rect.originY * world, width: side, height: side)
    }
}

// MARK: Zoom

nonisolated extension SlippyTileMath {
    /// The tile width every overlay here is drawn at: `MKTileOverlay`'s
    /// default.
    static let standardTileWidth: Double = 256

    /// The zoom at which one map point is one tile pixel: the world is 2²⁸ map
    /// points across and 2⁸ pixels at zoom 0, so 20. A scale of `2^k` is zoom
    /// `zoomOfUnitScale + k`.
    static let zoomOfUnitScale: Double = log2(MKMapSize.world.width / standardTileWidth)

    /// The deepest level ``zoom(forScale:tileWidth:)`` will report. Deeper than
    /// any provider's `maximumZ`, and small enough that `1 << zoom` stays
    /// positive: at 64 it is zero, and ``wrap(_:to:)`` divides by it.
    static let maximumZoom = 30

    /// The zoom a map drawn at `zoomScale` stands for, for tiles `tileWidth`
    /// pixels across. MapKit has no public API for this.
    ///
    /// Rounded half *up*, so a level covers scales in `[2^(k-0.5), 2^(k+0.5))`.
    /// It reads no display scale: a retina screen is served the same level.
    ///
    /// The tile renderer and the hiking-routes layer both read it, so the two
    /// agree. A wrong answer only blurs the map or fetches four times the
    /// tiles, so `TileZoomLevelTests` pins it.
    static func zoom(forScale zoomScale: Double, tileWidth: Double = standardTileWidth) -> Int {
        let tilesAcrossWorld = MKMapSize.world.width / tileWidth
        let level = log2(tilesAcrossWorld) + floor(log2(zoomScale) + 0.5)
        // `Int(_:)` traps on a non-finite `Double`, which a zero, negative or
        // NaN scale or width comes to here. MapKit passes none today.
        guard level.isFinite else { return level > 0 ? maximumZoom : 0 }
        return Int(level).clamped(to: 0...maximumZoom)
    }
}

/// A route's bounding box, with longitude as the cyclic quantity it is: a west
/// edge and an eastward span. A plain `min`/`max` interval would take a route
/// across the antimeridian the long way round, over almost the whole globe.
nonisolated struct TileBoundingBox: Sendable {
    private static let minimumCosineLatitude: Double = 0.01

    let southLat: Double
    let northLat: Double
    /// West edge, in [-180, 180).
    let westLon: Double
    /// Degrees east from `westLon` to the east edge, in [0, 360].
    let lonSpan: Double

    private init(southLat: Double, northLat: Double, westLon: Double, lonSpan: Double) {
        self.southLat = southLat
        self.northLat = northLat
        self.westLon = westLon
        self.lonSpan = lonSpan
    }

    /// `nil` for an empty route, which has no box to speak of.
    init?(route: [CLLocationCoordinate2D]) {
        guard !route.isEmpty else { return nil }

        var south = 90.0, north = -90.0
        for coordinate in route {
            south = min(south, coordinate.latitude)
            north = max(north, coordinate.latitude)
        }
        southLat = south
        northLat = north

        // The complement of the widest gap between neighboring longitudes
        // around the circle, the gap through ±180° included.
        guard let arc = CircularSpan(enclosing: route.map(\.longitude), period: 360) else { return nil }
        westLon = RouteGeometry.normalizedLongitude(arc.start)
        lonSpan = arc.length
    }

    /// The box a download recorded it was planned over
    /// (``OfflineDownloadRecord/footprint``).
    init(_ footprint: OfflineDownloadFootprint) {
        self.init(
            southLat: footprint.southLat,
            northLat: footprint.northLat,
            westLon: footprint.westLon,
            lonSpan: footprint.lonSpan
        )
    }

    /// This box as a download records it.
    var footprint: OfflineDownloadFootprint {
        OfflineDownloadFootprint(southLat: southLat, northLat: northLat, westLon: westLon, lonSpan: lonSpan)
    }

    /// Tile columns the box spans at zoom `z`, as a first column and a count.
    /// The run may pass the last column and continue from zero, so take each
    /// through ``SlippyTileMath/wrap(_:to:)``.
    func columns(at z: Int) -> (first: Int, count: Int) {
        let n = 1 << z
        // A box within one tile of reaching all the way round counts as doing
        // so: its east edge would land in the west edge's own column, and read
        // as a single one.
        guard lonSpan < 360 - 360 / Double(n) else { return (0, n) }

        let first = SlippyTileMath.wrap(SlippyTileMath.tileX(westLon, z: z), to: n)
        let eastLon = RouteGeometry.normalizedLongitude(westLon + lonSpan)
        let last = SlippyTileMath.wrap(SlippyTileMath.tileX(eastLon, z: z), to: n)
        var count = last - first + 1
        // The box runs through the antimeridian.
        if count <= 0 { count += n }
        return (first, min(count, n))
    }

    /// Tile rows the box spans at zoom `z`, north to south.
    func rows(at z: Int) -> (first: Int, count: Int) {
        let n = 1 << z
        let top = SlippyTileMath.clamp(SlippyTileMath.tileY(northLat, z: z), to: n)
        let bottom = SlippyTileMath.clamp(SlippyTileMath.tileY(southLat, z: z), to: n)
        return (top, bottom - top + 1)
    }

    /// How many tiles cover the box at zoom `z`, without building any.
    func tileCount(at z: Int) -> Int {
        columns(at: z).count * rows(at: z).count
    }

    /// Whether tile `z/x/y` falls inside the box, or merely clips it. Answered
    /// through the ``columns(at:)`` and ``rows(at:)`` the enumeration uses, so
    /// the two cannot drift apart.
    func contains(z: Int, x: Int, y: Int) -> Bool {
        let (firstRow, rowCount) = rows(at: z)
        guard y >= firstRow, y < firstRow + rowCount else { return false }
        let (firstColumn, columnCount) = columns(at: z)
        // Distance east from the first column, the long way round if need be.
        return SlippyTileMath.wrap(x - firstColumn, to: 1 << z) < columnCount
    }

    /// The box grown by `meters` on every side. Longitude degrees shrink toward
    /// the poles, so the east–west padding is scaled by the box's mid-latitude.
    func padded(byMeters meters: CLLocationDistance) -> Self {
        let latitudePadding = meters / RouteGeometry.metersPerDegreeLatitude
        let metersPerDegreeLongitude = max(
            RouteGeometry.metersPerDegreeLongitude(atLatitude: (southLat + northLat) / 2),
            Self.minimumCosineLatitude * RouteGeometry.metersPerDegreeLatitude
        )
        let longitudePadding = meters / metersPerDegreeLongitude

        return Self(
            // The projection's own domain rather than ±90.
            southLat: max(southLat - latitudePadding, -Mercator.latitudeLimit),
            northLat: min(northLat + latitudePadding, Mercator.latitudeLimit),
            westLon: RouteGeometry.normalizedLongitude(westLon - longitudePadding),
            lonSpan: min(lonSpan + 2 * longitudePadding, 360)
        )
    }
}
