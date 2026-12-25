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
//  The tier here is `StubTileMemory`, which goes by the limits it is given.
//  That Apple's `NSCache` does so too, with memory to spare, is checked
//  nowhere: on a machine that is short of it, it does not.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

@Suite("Tile renderer working set")
struct TileRendererWorkingSetTests {
    private static let zoom = 10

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
            cache: sandbox.cache,
            autoSaveStore: sandbox.store
        )
        if let maximumZ { overlay.maximumZ = maximumZ }
        return overlay
    }

    private static func key(z: Int, x: Int, y: Int) -> String {
        TileCacheKey.namespaced(providerID: "working_set_test", z: z, x: x, y: y)
    }

    /// The loop, closed. A view of 192 tiles of 1 MB is half again what the
    /// headroom holds. Before the map draws, the tier is the headroom alone;
    /// once it has drawn the view, the loads of what it missed all stay in.
    @Test("a view of more tiles than the headroom holds keeps every one of them in memory")
    func aViewLargerThanTheHeadroomStaysInMemory() throws {
        let tile = try #require(Fixture.fullSizeTileImage(scale: 2))
        let cost = TileCache.decodedByteCost(of: tile)
        let columns = Self.column...(Self.column + 15)
        let rows = Self.row...(Self.row + 11)
        let keys = columns.flatMap { x in rows.map { Self.key(z: Self.zoom, x: x, y: $0) } }
        #expect(keys.count * cost > TileCache.memoryByteLimit)

        let overlay = makeOverlay()
        let renderer = CachingTileOverlayRenderer(overlay: overlay, gate: gate)
        try renderer.drawPass(columns: columns, rows: rows, zoom: Self.zoom)
        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit)

        // What the draw's loads would bring back from disk, one tile at a
        // time, the first of them pricing the tile. Not filed as the map's,
        // or `DrawnTileHold` would have them whatever the limit.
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
        try renderer.drawPass(
            columns: (Self.column * 4)...(Self.column * 4 + 3),
            rows: (Self.row * 4)...(Self.row * 4 + 3),
            zoom: Self.zoom + 2
        )

        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit + cost)
    }

    /// What the map does when it takes its tile overlay off, for Apple's map
    /// or another map's overlay. Apple's draws no tiles, so nothing else
    /// would bring the ceiling down.
    @Test("forgetting the drawn tiles lets the tier down to the headroom")
    func forgettingTheViewLetsTheTierDown() throws {
        let tile = try #require(Fixture.fullSizeTileImage(scale: 2))
        let columns = Self.column...(Self.column + 15)
        let rows = Self.row...(Self.row + 11)
        let keys = columns.flatMap { x in rows.map { Self.key(z: Self.zoom, x: x, y: $0) } }
        sandbox.cache.cacheInMemory(tile, storedAt: Date(), forKey: keys[0])
        let overlay = makeOverlay()
        let renderer = CachingTileOverlayRenderer(overlay: overlay, gate: gate)
        try renderer.drawPass(columns: columns, rows: rows, zoom: Self.zoom)
        #expect(sandbox.cache.memoryLimits.bytes > TileCache.memoryByteLimit)

        sandbox.cache.forgetDrawnTiles()

        #expect(sandbox.cache.memoryLimits.bytes == TileCache.memoryByteLimit)
    }
}
