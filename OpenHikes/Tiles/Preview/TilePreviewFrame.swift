//
//  TilePreviewFrame.swift
//  OpenHikes
//
//  The patch of ground a map card on *Map Modes* is drawn from, and what each
//  catalog entry draws it with. `TilePreviewRenderer` draws them.
//

import CoreLocation
import Foundation
import OpenHikesShared

/// A square block of tiles at one zoom: the ground every map card shows, so the
/// cards differ only in how they draw it. Snapped to the tile grid rather than
/// centred on the hiker, so the cache already holds it the next time *Map
/// Modes* opens. For a commercial source that is one billed request a tile for
/// each neighbourhood, not for each visit.
nonisolated struct TilePreviewFrame: Hashable, Sendable {
    /// Trail level: paths, contours and hillshading all draw.
    static let defaultZoom = 14
    /// Two by two: a 256-pixel tile is never stretched across a card, and a
    /// source is asked at most four requests.
    static let tilesPerSide = 2

    /// Where the cards are drawn when the hiker's position is unknown: the
    /// Königssee valley, with a lake, a forest, a summit and a marked path
    /// inside one block.
    static let fallbackCoordinate = CLLocationCoordinate2D(
        latitude: fallbackLatitude,
        longitude: fallbackLongitude
    )
    private static let fallbackLatitude = 47.5536
    private static let fallbackLongitude = 12.9752

    let z: Int
    /// West column, already wrapped into the zoom's range.
    let x: Int
    /// North row, kept in range so the block never runs off the projection.
    let y: Int

    /// The block around `coordinate`, which lies in its middle half.
    init(around coordinate: CLLocationCoordinate2D, z: Int = Self.defaultZoom) {
        let count = 1 << z
        let unitX = Mercator.wrappedUnitX(Mercator.unitX(longitude: coordinate.longitude))
        let unitY = Mercator.unitY(latitude: coordinate.latitude)
        let column = unitX * Double(count)
        let row = unitY * Double(count)
        let westward = column - floor(column) < 0.5
        let northward = row - floor(row) < 0.5
        self.z = z
        x = SlippyTileMath.wrap(Int(floor(column)) - (westward ? 1 : 0), to: count)
        y = min(
            max(Int(floor(row)) - (northward ? 1 : 0), 0),
            count - Self.tilesPerSide
        )
    }

    /// One tile of the block, and where it is drawn in it.
    struct Tile: Hashable, Sendable {
        let z: Int
        let x: Int
        let y: Int
        /// Position in the block, from its north-west corner.
        let column: Int
        let row: Int
    }

    /// Row by row from the north-west corner. Columns wrap at the antimeridian.
    var tiles: [Tile] {
        let count = 1 << z
        return (0 ..< Self.tilesPerSide).flatMap { row in
            (0 ..< Self.tilesPerSide).map { column in
                Tile(
                    z: z,
                    x: SlippyTileMath.wrap(x + column, to: count),
                    y: y + row,
                    column: column,
                    row: row
                )
            }
        }
    }

    /// The block as a fraction of the world, for a snapshotter. Its width may
    /// run past 1 at the antimeridian, which `MKMapRect` reads as a rect
    /// spanning it.
    var unitRect: (originX: Double, originY: Double, side: Double) {
        let corner = SlippyTileMath.unitRect(z: z, x: x, y: y)
        return (corner.originX, corner.originY, corner.side * Double(Self.tilesPerSide))
    }
}

/// What a catalog entry's card is drawn from.
nonisolated enum TilePreviewSource: Equatable, Sendable {
    /// One of MapKit's own maps, snapshotted over the same block.
    case systemMap(SystemMapStyle)
    /// The provider's raster tiles, through the tile cache under its own id.
    case tiles(providerID: String, urlTemplate: String)
    /// Nothing can be drawn: a key-gated source whose key did not resolve in
    /// this build, so asking would only collect 401s.
    case unavailable

    /// Takes the key rather than looking it up, so the rule is testable without
    /// a bundle.
    init(_ provider: TileProvider, apiKey: String?) {
        if let style = provider.systemStyle {
            self = .systemMap(style)
        } else if provider.isUsable(withKey: apiKey) {
            self = .tiles(
                providerID: provider.id,
                urlTemplate: provider.resolvedTemplate(apiKey: apiKey ?? "")
            )
        } else {
            self = .unavailable
        }
    }

    /// The URL for one tile of the block, or `nil` when this source draws no
    /// tiles or its template does not form one.
    func url(for tile: TilePreviewFrame.Tile) -> URL? {
        guard case let .tiles(_, template) = self else { return nil }
        return TileProvider.url(template: template, z: tile.z, x: tile.x, y: tile.y)
    }

    /// The tile's key in ``TileCache``, the same the map's overlay files it
    /// under, so a card and the map reuse each other's tiles.
    func cacheKey(for tile: TilePreviewFrame.Tile) -> String? {
        guard case let .tiles(providerID, _) = self else { return nil }
        return TileCacheKey.namespaced(providerID: providerID, z: tile.z, x: tile.x, y: tile.y)
    }
}
