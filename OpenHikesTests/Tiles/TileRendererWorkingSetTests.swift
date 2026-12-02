//
//  TileRendererWorkingSetTests.swift
//  OpenHikesTests
//
//  The renderer telling the cache what it draws, and the memory tier then
//  holding all of it. A tilted map in a big window drew more tiles than the
//  tier's old fixed 128 MB held, and each tile loaded back evicted another
//  on screen, whose redraw missed in turn: the map reloaded without end. The
//  budget itself is `TileMemoryBudgetTests`.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

@Suite("Tile renderer working set")
struct TileRendererWorkingSetTests {
    private static let zoom = 10
    private static let pixelsPerTile = 4

    /// An Alpine column and row at ``zoom``.
    private static let column = 544
    private static let row = 360

    private let sandbox = TileSandbox(reachable: false)
    /// The suite's own, so the cold loads a draw starts never queue on the
    /// app's gate, nor outlive the suite there.
    private let gate = TileLoadGate()

    private func makeOverlay(maximumZ: Int? = nil) -> TileOverlay {
        let overlay = TileOverlay(
            providerID: "working_set_test",
            urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
            cache: sandbox.cache,
            autoSaveStore: sandbox.store
        )
        if let maximumZ { overlay.maximumZ = maximumZ }
        return overlay
    }

    private static func key(z: Int, x: Int, y: Int) -> String {
        TileCacheKey.namespaced(providerID: "working_set_test", z: z, x: x, y: y)
    }

    /// Draws `columns` by `rows` tiles at `zoom` in one call, on a canvas a
    /// few pixels a tile.
    private func draw(
        _ overlay: TileOverlay,
        with renderer: CachingTileOverlayRenderer,
        zoom: Int,
        columns: Range<Int>,
        rows: Range<Int>
    ) throws {
        let tileMapSize = MKMapSize.world.width / Double(1 << zoom)
        let width = columns.count * Self.pixelsPerTile
        let height = rows.count * Self.pixelsPerTile
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let pixelsPerMapPoint = Double(Self.pixelsPerTile) / tileMapSize
        context.scaleBy(x: pixelsPerMapPoint, y: pixelsPerMapPoint)
        context.translateBy(x: -Double(columns.lowerBound) * tileMapSize, y: -Double(rows.lowerBound) * tileMapSize)
        let mapRect = MKMapRect(
            x: Double(columns.lowerBound) * tileMapSize,
            y: Double(rows.lowerBound) * tileMapSize,
            width: Double(columns.count) * tileMapSize,
            height: Double(rows.count) * tileMapSize
        )
        // The scale at which one of the overlay's tiles is one tile wide on
        // screen, which is what makes the renderer read the level as `zoom`.
        let zoomScale = MKZoomScale(Double(overlay.tileSize.width) / tileMapSize)
        renderer.draw(mapRect, zoomScale: zoomScale, in: context)
    }

    /// The loop, closed. A view of 192 tiles of 1 MB is half again what the
    /// headroom holds. Before the map draws, the tier is the headroom alone;
    /// once it has drawn the view, the loads of what it missed all stay in.
    @Test("a view of more tiles than the headroom holds keeps every one of them in memory")
    func aViewLargerThanTheHeadroomStaysInMemory() throws {
        let tile = try #require(Fixture.fullSizeTileImage(scale: 2))
        let cost = TileCache.decodedByteCost(of: tile)
        let columns = Self.column..<(Self.column + 16)
        let rows = Self.row..<(Self.row + 12)
        let keys = columns.flatMap { x in rows.map { Self.key(z: Self.zoom, x: x, y: $0) } }
        #expect(keys.count * cost > TileCache.memoryByteLimit)

        let overlay = makeOverlay()
        let renderer = CachingTileOverlayRenderer(overlay: overlay, gate: gate)
        try draw(overlay, with: renderer, zoom: Self.zoom, columns: columns, rows: rows)
        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit)

        // What the draw's loads would bring back from disk, one tile at a
        // time, the first of them pricing the tile.
        for key in keys { sandbox.cache.cacheInMemory(tile, storedAt: Date(), forKey: key) }

        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit + keys.count * cost)
        let missing = keys.filter { sandbox.cache.memoryImage(forKey: $0) == nil }
        #expect(missing.isEmpty, "\(missing.count) of the view's \(keys.count) tiles were evicted by its own loads")
    }

    /// Beyond the source's deepest level every screen tile is cropped from
    /// one ancestor, and that one tile is all the tier holds for them.
    @Test("overzoomed tiles count once, as the ancestor they are drawn from")
    func overzoomedTilesCountTheirAncestor() throws {
        let tile = try #require(Fixture.fullSizeTileImage(scale: 2))
        let cost = TileCache.decodedByteCost(of: tile)
        sandbox.cache.cacheInMemory(tile, storedAt: Date(), forKey: Self.key(z: Self.zoom, x: Self.column, y: Self.row))

        let overlay = makeOverlay(maximumZ: Self.zoom)
        let renderer = CachingTileOverlayRenderer(overlay: overlay, gate: gate)
        // The four by four tiles two levels down that the ancestor holds.
        try draw(
            overlay,
            with: renderer,
            zoom: Self.zoom + 2,
            columns: (Self.column * 4)..<(Self.column * 4 + 4),
            rows: (Self.row * 4)..<(Self.row * 4 + 4)
        )

        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit + cost)
    }

    /// What the map does when it takes its tile overlay off, for Apple's map
    /// or another map's overlay. Apple's draws no tiles, so nothing else
    /// would bring the ceiling down.
    @Test("forgetting the drawn tiles lets the tier down to the headroom")
    func forgettingTheViewLetsTheTierDown() throws {
        let tile = try #require(Fixture.fullSizeTileImage(scale: 2))
        let columns = Self.column..<(Self.column + 16)
        let rows = Self.row..<(Self.row + 12)
        let keys = columns.flatMap { x in rows.map { Self.key(z: Self.zoom, x: x, y: $0) } }
        sandbox.cache.cacheInMemory(tile, storedAt: Date(), forKey: keys[0])
        let overlay = makeOverlay()
        let renderer = CachingTileOverlayRenderer(overlay: overlay, gate: gate)
        try draw(overlay, with: renderer, zoom: Self.zoom, columns: columns, rows: rows)
        #expect(sandbox.cache.memoryLimits.bytes > TileCache.memoryByteLimit)

        sandbox.cache.forgetDrawnTiles()

        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit)
    }
}
