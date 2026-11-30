//
//  SlippyTileMath.swift
//  OpenHikes
//
//  Shared slippy-map (OSM/Google-style) tile math: coordinate <-> tile index
//  conversions used by both the bulk downloader and the auto-save corridor,
//  the ground a tile covers, and the zoom a map's scale stands for.
//
//  Each is written here once. The ground a tile covers was worked out by
//  hand in the overlay's path, the tile renderer's draw and the preview
//  frame, and the zoom a scale stands for had two formulas, the tile
//  renderer's and the hiking-routes layer's, that agreed only because both
//  added 20 before rounding. `TileZoomLevelTests` holds the layer to the
//  level the map's own tiles are drawn at.
//
//  The projection itself lives in `Mercator` (OpenHikesShared), shared with
//  the widget's basemap registration — a tile index is just unit Mercator
//  scaled by the zoom level's tile count and floored, so there's no reason
//  for a second copy of the `tan`/`log` to exist here.
//

import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import OpenHikesShared

/// `nonisolated`: used from both main-actor UI code and off-main tile-loading
/// code (``AutoSaveTileStore``, ``TileCache``'s callers).
nonisolated enum SlippyTileMath {
    /// Slippy-map tile column for a longitude at zoom `z`.
    static func tileX(_ lon: Double, z: Int) -> Int {
        Int(floor(Mercator.unitX(longitude: lon) * Double(1 << z)))
    }

    /// Slippy-map tile row for a latitude at zoom `z`.
    static func tileY(_ lat: Double, z: Int) -> Int {
        Int(floor(Mercator.unitY(latitude: lat) * Double(1 << z)))
    }

    static func clamp(_ value: Int, to n: Int) -> Int { min(max(value, 0), n - 1) }

    /// Wraps a tile column into the valid `[0, n)` range. Tile columns are
    /// cyclic (longitude wraps at ±180°), so as the map pans/scrolls
    /// continuously around the world MapKit can hand out columns outside this
    /// range — use this (not `clamp`) for x; `clamp` for y, since latitude is
    /// bounded and doesn't wrap.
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
    /// so one past the last lands a world's width further east, which is
    /// where a rect spanning the antimeridian wants it.
    static func unitRect(z: Int, x: Int, y: Int) -> (originX: Double, originY: Double, side: Double) {
        let side = 1 / Double(1 << z)
        return (Double(x) * side, Double(y) * side, side)
    }

    /// The ground tile `z/x/y` covers, in map points — see
    /// ``unitRect(z:x:y:)``.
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
    /// default, which neither `TileOverlay` nor the hiking-routes layer
    /// overrides.
    static let standardTileWidth: Double = 256

    /// The zoom at which one map point is one tile pixel of a standard tile:
    /// the world is 2²⁸ map points across and 2⁸ pixels at zoom 0, so 20. A
    /// scale of `2^k` tile pixels to the map point is zoom
    /// `zoomOfUnitScale + k`.
    static let zoomOfUnitScale: Double = log2(MKMapSize.world.width / standardTileWidth)

    /// The deepest level ``zoom(forScale:tileWidth:)`` will report.
    ///
    /// Eight levels past the deepest `maximumZ` any provider here declares, so
    /// it cannot shorten a real map, and far enough below the width of an
    /// `Int` that `1 << zoom` stays a positive tile count. That second part is
    /// the one that matters: at 64 the shift yields zero, and
    /// ``wrap(_:to:)`` divides by it.
    static let maximumZoom = 30

    /// The zoom a map drawn at `zoomScale` stands for, for tiles `tileWidth`
    /// pixels across. MapKit has no public API for this.
    ///
    /// The level is `log2` of how many tiles span the world at this scale,
    /// rounded half *up* — so the scale exactly halfway between two levels
    /// draws the deeper one, and a level covers scales in
    /// `[2^(k-0.5), 2^(k+0.5))`. Doubling the scale adds exactly one level;
    /// doubling the tile width takes one away, which is the only way a
    /// display scale enters — this reads no `contentScaleFactor`, because a
    /// retina screen is served the same level as an `@2x` asset rather than a
    /// deeper level.
    ///
    /// The tile renderer and the hiking-routes layer both read it, so the
    /// layer is drawn at the level the map's own tiles are. A wrong answer is
    /// invisible — the map is uniformly blurry or fetches four times the
    /// tiles it needs, and nothing throws, logs or crashes — so
    /// `TileZoomLevelTests` pins it.
    static func zoom(forScale zoomScale: Double, tileWidth: Double = standardTileWidth) -> Int {
        let tilesAcrossWorld = MKMapSize.world.width / tileWidth
        let level = log2(tilesAcrossWorld) + floor(log2(zoomScale) + 0.5)
        // `Int(_:)` traps on a non-finite `Double`, and every degenerate input
        // reaches it as one: a zero, negative or NaN scale (or tile width)
        // makes `log2` return -infinity or NaN, and an infinite scale or a
        // zero width makes it +infinity. MapKit passes neither today, so this
        // is a guard against a future caller rather than a live crash — but
        // the trap it replaces is unconditional, and answering it with the
        // whole world (or the deepest level) is the only interpretation that
        // still draws something.
        guard level.isFinite else { return level > 0 ? maximumZoom : 0 }
        return min(maximumZoom, max(0, Int(level)))
    }
}

/// A route's bounding box, with longitude treated as the cyclic quantity it is.
///
/// Taken as a plain `min`/`max` interval, a route that crosses the antimeridian
/// comes out spanning almost the entire globe — the long way round, rather than
/// the few kilometres the trail actually covers. So this stores a west edge and
/// an eastward span, and picks whichever of the two arcs through the route's
/// points is shorter. Latitude is bounded and doesn't wrap, so it stays a plain
/// interval.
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

        // The enclosing arc is the complement of the widest gap between
        // neighbouring longitudes around the circle — including the gap that
        // runs through ±180°, which is the one an ordinary route falls in.
        // The widget's basemap measures its arc with the same one, in unit x.
        guard let arc = CircularSpan(enclosing: route.map(\.longitude), period: 360) else { return nil }
        westLon = RouteGeometry.normalizedLongitude(arc.start)
        lonSpan = arc.length
    }

    /// The box a download recorded it was planned over — see
    /// ``OfflineDownloadRecord/footprint``.
    init(_ footprint: OfflineDownloadFootprint) {
        self.init(
            southLat: footprint.southLat,
            northLat: footprint.northLat,
            westLon: footprint.westLon,
            lonSpan: footprint.lonSpan
        )
    }

    /// This box as a download records it, so the grid can be recomputed from
    /// it after the route has moved on.
    var footprint: OfflineDownloadFootprint {
        OfflineDownloadFootprint(southLat: southLat, northLat: northLat, westLon: westLon, lonSpan: lonSpan)
    }

    /// Tile columns the box spans at zoom `z`, as a first column and a count.
    /// The run may pass the last column and continue from zero, so callers must
    /// take each column through ``SlippyTileMath/wrap(_:to:)``.
    func columns(at z: Int) -> (first: Int, count: Int) {
        let n = 1 << z
        // A box within one tile of reaching all the way round is treated as
        // doing so. Past that point the east edge lands back inside the west
        // edge's own column, and the arithmetic below can't tell "the whole
        // world" from "a single column" — it would answer the latter.
        guard lonSpan < 360 - 360 / Double(n) else { return (0, n) }

        let first = SlippyTileMath.wrap(SlippyTileMath.tileX(westLon, z: z), to: n)
        let eastLon = RouteGeometry.normalizedLongitude(westLon + lonSpan)
        let last = SlippyTileMath.wrap(SlippyTileMath.tileX(eastLon, z: z), to: n)
        var count = last - first + 1
        // The east edge lies west of the west edge in column numbering — the box
        // runs through the antimeridian.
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

    /// How many tiles cover the box at zoom `z` — the cost of adding that level,
    /// answered without building any of them.
    func tileCount(at z: Int) -> Int {
        columns(at: z).count * rows(at: z).count
    }

    /// Whether tile `z/x/y` falls inside the box.
    ///
    /// Answered in tile-index space, through the very same ``columns(at:)`` and
    /// ``rows(at:)`` the enumeration uses, so "is this tile in the box?" and
    /// "would this tile be enumerated?" cannot drift apart — and so the
    /// antimeridian is handled once, here, rather than by a second comparison
    /// in degrees that would have to rediscover the wrap.
    ///
    /// Edge-inclusive: a tile that merely clips the box counts, because the
    /// column and row runs are floored from the box's own edges.
    func contains(z: Int, x: Int, y: Int) -> Bool {
        let (firstRow, rowCount) = rows(at: z)
        guard y >= firstRow, y < firstRow + rowCount else { return false }
        let (firstColumn, columnCount) = columns(at: z)
        // Distance east from the first column, the long way round if need be —
        // which is exactly the order the enumeration walks them in.
        return SlippyTileMath.wrap(x - firstColumn, to: 1 << z) < columnCount
    }

    /// The box grown by `meters` on every side — "near this trail" rather than
    /// "on it".
    ///
    /// Longitude degrees shrink toward the poles, so the east–west padding is
    /// scaled by the box's mid-latitude. Padding a cyclic span can only ever
    /// reach the whole way round, never overshoot into a second lap.
    func padded(byMeters meters: CLLocationDistance) -> Self {
        let latitudePadding = meters / RouteGeometry.metersPerDegreeLatitude
        let metersPerDegreeLongitude = max(
            RouteGeometry.metersPerDegreeLongitude(atLatitude: (southLat + northLat) / 2),
            Self.minimumCosineLatitude * RouteGeometry.metersPerDegreeLatitude
        )
        let longitudePadding = meters / metersPerDegreeLongitude

        return Self(
            // Clamped to the projection's own domain rather than to ±90: a box
            // padded past the Mercator limit has no more world to include.
            southLat: max(southLat - latitudePadding, -Mercator.latitudeLimit),
            northLat: min(northLat + latitudePadding, Mercator.latitudeLimit),
            westLon: RouteGeometry.normalizedLongitude(westLon - longitudePadding),
            lonSpan: min(lonSpan + 2 * longitudePadding, 360)
        )
    }
}
