//
//  TileTestSupport.swift
//  OpenHikesTests
//
//  What several tile suites need and the app does not.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing

nonisolated extension Fixture {
    /// The catalog's entries that fetch raster tiles, for the checks that say
    /// nothing about a map MapKit draws.
    static let rasterProviders: [TileProvider] = TileProvider.all.filter { !$0.usesSystemBaseMap }
}

nonisolated extension AutoSaveTileStore {
    /// Points the store at a route in one call: the two steps
    /// ``AutoSaveController`` takes, with the corridor built where the caller
    /// is rather than off the main actor between them.
    func setActiveHike(id: UUID, route: [CLLocationCoordinate2D], knownKeys: Set<String>) {
        beginActiveHike(id: id, knownKeys: knownKeys)
        updateCorridor(TileBoundingBox(route: route)?.padded(byMeters: Self.corridorBufferMeters), for: id)
    }
}

nonisolated extension CachingTileOverlayRenderer {
    /// A tile by its column and row, which may lie past the edge of the world
    /// as MapKit's rects can.
    struct Tile: Hashable, CustomStringConvertible {
        let x: Int
        let y: Int
        var description: String { "\(x)/\(y)" }

        static func all(columns: ClosedRange<Int>, rows: ClosedRange<Int>) -> Set<Self> {
            Set(columns.flatMap { x in rows.map { Self(x: x, y: $0) } })
        }
    }

    /// One draw pass over the tiles of `columns` and `rows` at `zoom`, or over
    /// `mapRect` alone, on a canvas spanning those tiles: which of them it
    /// painted.
    @discardableResult func drawPass(
        columns: ClosedRange<Int>,
        rows: ClosedRange<Int>,
        zoom: Int,
        over mapRect: MKMapRect? = nil
    ) throws -> Set<Tile> {
        let pixelsPerTile = 8
        let tileMapSize = MKMapSize.world.width / Double(1 << zoom)
        let ground = MKMapRect(
            x: Double(columns.lowerBound) * tileMapSize,
            y: Double(rows.lowerBound) * tileMapSize,
            width: Double(columns.count) * tileMapSize,
            height: Double(rows.count) * tileMapSize
        )
        let context = try VectorTileFixture.canvas(
            width: columns.count * pixelsPerTile,
            height: rows.count * pixelsPerTile
        )
        // Flipped as MapKit's contexts are, so a row of memory is a row of
        // map, then scaled and moved so the canvas spans `ground`.
        let pixelsPerMapPoint = Double(pixelsPerTile) / tileMapSize
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: pixelsPerMapPoint, y: -pixelsPerMapPoint)
        context.translateBy(x: -ground.minX, y: -ground.minY)
        // The scale at which a tile is one tile wide on screen, which is what
        // makes the renderer read the level as `zoom`.
        draw(mapRect ?? ground, zoomScale: MKZoomScale(SlippyTileMath.standardTileWidth / tileMapSize), in: context)

        let picture = try Picture(#require(context.makeImage()))
        let middle = pixelsPerTile / 2
        return Tile.all(columns: columns, rows: rows).filter { tile in
            let x = (tile.x - columns.lowerBound) * pixelsPerTile + middle
            let y = (tile.y - rows.lowerBound) * pixelsPerTile + middle
            return picture[x, y].alpha != 0
        }
    }
}
