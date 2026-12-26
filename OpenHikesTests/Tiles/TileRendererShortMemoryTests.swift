//
//  TileRendererShortMemoryTests.swift
//  OpenHikesTests
//
//  The map on a device that is short of memory, whose `NSCache` keeps nothing:
//  each tile is loaded once and drawn, because `DrawnTileHold` keeps those the
//  map is drawing, and only those.
//
//  Serialized for the reason `TileRendererSavedTileTests` is.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

@Suite("Tile renderer short of memory", .serialized, .timeLimit(.minutes(1)))
struct TileRendererShortMemoryTests {
    /// Where the tile comes from.
    nonisolated enum Source: CaseIterable, Sendable {
        case browsed
        /// Offline, past its age, so drawn as stale.
        case savedPastItsAge
        case server
    }

    nonisolated private static let providerID = TileProvider.openStreetMapRaster.id
    private static let path = path(0)

    private static func path(_ column: Int) -> MKTileOverlayPath {
        MKTileOverlayPath(x: 8600 + column, y: 5800, z: 14, contentScaleFactor: 2)
    }

    private static func key(_ path: MKTileOverlayPath, of providerID: String = providerID) -> String {
        TileCacheKey.namespaced(providerID: providerID, z: path.z, x: path.x, y: path.y)
    }

    private static func renderer(
        on stub: TileSandbox,
        of providerID: String = providerID
    ) -> CachingTileOverlayRenderer {
        let overlay = TileOverlay(providerID: providerID, cache: stub.cache, autoSaveStore: stub.store)
        return CachingTileOverlayRenderer(overlay: overlay, gate: TileLoadGate())
    }

    /// Runs the draw pass over one tile, and says whether it painted.
    @discardableResult private static func paints(
        _ renderer: CachingTileOverlayRenderer,
        at path: MKTileOverlayPath = path
    ) throws -> Bool {
        try !renderer.drawPass(columns: path.x...path.x, rows: path.y...path.y, zoom: path.z).isEmpty
    }

    /// The draw that misses the tile, and the load it starts.
    private static func bringIn(
        on renderer: CachingTileOverlayRenderer,
        at path: MKTileOverlayPath = path
    ) async throws {
        let redraws = renderer.redrawCount(at: path)
        #expect(try !paints(renderer, at: path), "precondition: the tile is not in memory")
        await settleDelegateHop(until: "the tile is loaded and drawn again") {
            renderer.redrawCount(at: path) > redraws
        }
    }

    @Test("a tile is drawn by the redraw its load asks for, and is not loaded again", arguments: Source.allCases)
    func drawnOnceLoaded(from source: Source) async throws {
        let stub = TileSandbox(
            reachable: source != .savedPastItsAge,
            scripted: true,
            memory: StubTileMemory(isShortOfMemory: true)
        )
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        switch source {
        case .browsed: try stub.browse(key: Self.key(Self.path))
        case .savedPastItsAge: try stub.place(in: stub.savedFile(for: Self.key(Self.path)), agedByDays: 8)
        case .server: break
        }
        let renderer = Self.renderer(on: stub)

        try await Self.bringIn(on: renderer)
        #expect(try Self.paints(renderer))
        #expect(try Self.paints(renderer), "and by any other draw of the same view")

        // A load either draw had started would be done before this one.
        try stub.browse(key: Self.key(Self.path(1)))
        try await Self.bringIn(on: renderer, at: Self.path(1))
        #expect(renderer.redrawCount(at: Self.path) == 1)
        #expect(StubTileProtocol.requestCount == (source == .server ? 1 : 0))
    }

    @Test("a view drawn from memory is still drawn when the shortage empties it")
    func shortageComesOverADrawnView() throws {
        let memory = StubTileMemory()
        let stub = TileSandbox(reachable: false, memory: memory)
        let columns = Self.path.x...(Self.path.x + 7)
        let rows = Self.path.y...(Self.path.y + 3)
        let tile = try #require(Fixture.tileImage())
        for x in columns {
            for y in rows {
                let key = Self.key(MKTileOverlayPath(x: x, y: y, z: 14, contentScaleFactor: 2))
                stub.cache.cacheInMemory(tile, storedAt: Date(), forKey: key)
            }
        }
        let renderer = Self.renderer(on: stub)
        #expect(try renderer.drawPass(columns: columns, rows: rows, zoom: 14).count == columns.count * rows.count)

        memory.runShortOfMemory()

        #expect(try renderer.drawPass(columns: columns, rows: rows, zoom: 14).count == columns.count * rows.count)
    }

    /// Such a tile is on no disk, so each load of it is a request.
    @Test("a tile drawn without its extras is asked for once")
    func provisionalTileIsAskedForOnce() async throws {
        let drawnID = TileProvider.openStreetMap.id
        var source = VectorTileServerFixture.source
        source.extras = .init(archiveURL: VectorTileServerFixture.server.appending(path: "extras"), minimumZ: 14)
        let stub = TileSandbox(
            scripted: true,
            vectorSource: source,
            memory: StubTileMemory(isShortOfMemory: true)
        )
        defer { stub.tearDown() }
        let landTile = VectorTileFixture.landTile
        StubTileProtocol.respond { url in
            url.path.hasPrefix("/extras") ? .status(500) : .init(data: landTile)
        }
        let renderer = Self.renderer(on: stub, of: drawnID)

        try await Self.bringIn(on: renderer)
        let asked = StubTileProtocol.requestCount
        #expect(!stub.isBrowsed(Self.key(Self.path, of: drawnID)), "precondition: it is on no disk")

        #expect(try Self.paints(renderer))
        try stub.browse(key: Self.key(Self.path(1), of: drawnID))
        try await Self.bringIn(on: renderer, at: Self.path(1))
        #expect(renderer.redrawCount(at: Self.path) == 1)
        #expect(StubTileProtocol.requestCount == asked)
    }

    /// By the time a slow server answers, the map has drawn more than two
    /// measures of other ground.
    @Test("a tile that was long on its way is still drawn")
    func slowTileIsDrawn() async throws {
        let stub = TileSandbox(scripted: true, memory: StubTileMemory(isShortOfMemory: true))
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let renderer = Self.renderer(on: stub)
        try Self.paints(renderer)
        await StubTileProtocol.waitForRequest()

        let asked = ContinuousClock.now
        for measure in 1...3 {
            stub.cache.noteDrawn([Self.key(Self.path(measure))], at: asked + TileMemoryBudget.measureLength * measure)
        }
        StubTileProtocol.releaseResponses()
        await settleDelegateHop(until: "the tile is loaded and drawn again") {
            renderer.redrawCount(at: Self.path) == 1
        }

        #expect(try Self.paints(renderer))
    }

    /// A load may be done before the draw call that asked for it is.
    @Test("a tile that lands before the map has drawn anything is held")
    func tileAheadOfTheFirstDrawIsHeld() async throws {
        let stub = TileSandbox(reachable: false, memory: StubTileMemory(isShortOfMemory: true))
        try stub.browse(key: Self.key(Self.path))

        _ = await stub.cache.loadStoredTileResult(forKey: Self.key(Self.path))

        #expect(stub.cache.memoryImage(forKey: Self.key(Self.path)) != nil)
    }

    @Test("a tile that was on its way when the map was changed is not held for the new one")
    func tileOfTheMapBeforeIsNotHeld() async {
        let stub = TileSandbox(scripted: true, memory: StubTileMemory(isShortOfMemory: true))
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let load = Task { await stub.cache.loadTileResult(forKey: Self.key(Self.path), isForMap: true) }
        await StubTileProtocol.waitForRequest()

        stub.cache.forgetDrawnTiles()
        stub.cache.noteDrawn([Self.key(Self.path, of: TileProvider.openHikesDark.id)])
        StubTileProtocol.releaseResponses()

        #expect(await load.value.image != nil, "precondition: the tile came")
        #expect(stub.cache.memoryImage(forKey: Self.key(Self.path)) == nil)
    }

    @Test("the other colors stand in for a tile that is missing, for as long as they are drawn")
    func standInIsDrawn() async throws {
        let stub = TileSandbox(reachable: false, memory: StubTileMemory(isShortOfMemory: true))
        let key = Self.key(Self.path, of: TileProvider.openStreetMap.id)
        try stub.browse(key: key)
        let renderer = Self.renderer(on: stub, of: TileProvider.openHikesDark.id)

        try await Self.bringIn(on: renderer)
        let standIn = try #require(stub.cache.memoryImage(forKey: key))

        for measure in 1...4 {
            #expect(try Self.paints(renderer))
            // The map draws on, elsewhere.
            stub.cache.noteDrawn([Self.key(Self.path(1))], at: .now + TileMemoryBudget.measureLength * measure)
        }
        // The missing tile's own load can ask for another redraw of the same
        // stand-in. Reading it again from disk would give us a new image.
        #expect(stub.cache.memoryImage(forKey: key) === standIn)
    }

    @Test("a fresh copy is drawn in place of the stale one that is held")
    func freshCopyReplacesTheHeldOne() async throws {
        let stub = TileSandbox(scripted: true, memory: StubTileMemory(isShortOfMemory: true))
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        let key = Self.key(Self.path)
        try stub.place(in: stub.savedFile(for: key), agedByDays: 8)
        let renderer = Self.renderer(on: stub)

        try Self.paints(renderer)
        await settleDelegateHop(until: "the saved copy, then the fresh one, is drawn again") {
            renderer.redrawCount(at: Self.path) == 2
        }

        #expect(TileRendererSavedTileTests.holdsCurrentTile(stub.cache, forKey: key))
    }

    // MARK: What lets go of the tiles

    /// Two tiles the map is drawing, half a world apart, on a device short of
    /// memory: nothing but the hold has them.
    private static func drawnTiles() throws -> (stub: TileSandbox, near: String, far: String) {
        let stub = TileSandbox(reachable: false, memory: StubTileMemory(isShortOfMemory: true))
        let near = key(path)
        let far = key(MKTileOverlayPath(x: 100, y: 5800, z: 14, contentScaleFactor: 2))
        try load([near, far], into: stub)
        #expect(stub.cache.memoryImage(forKey: near) != nil, "precondition: held")
        #expect(stub.cache.memoryImage(forKey: far) != nil, "precondition: held")
        return (stub, near, far)
    }

    /// As the map's loads file them.
    private static func load(_ keys: [String], into stub: TileSandbox) throws {
        let tile = try #require(Fixture.tileImage())
        for key in keys { stub.cache.cacheInMemory(tile, storedAt: Date(), forKey: key, mapRound: stub.cache.mapRound) }
    }

    @Test("taking the overlay off lets go of every tile")
    func overlayOffLetsGo() throws {
        let (stub, near, far) = try Self.drawnTiles()

        stub.cache.forgetDrawnTiles()

        #expect(stub.cache.memoryImage(forKey: near) == nil)
        #expect(stub.cache.memoryImage(forKey: far) == nil)
    }

    @Test("a memory warning lets go of the tiles off the screen, and keeps those on it")
    func memoryWarningKeepsTheScreen() throws {
        let (stub, near, far) = try Self.drawnTiles()

        stub.cache.releaseDrawnTiles(outside: Self.path.mapRect)

        #expect(stub.cache.memoryImage(forKey: near) != nil)
        #expect(stub.cache.memoryImage(forKey: far) == nil)
    }

    @Test("a screen across the 180th meridian keeps the tiles on both its sides")
    func memoryWarningAcrossTheMeridian() throws {
        let stub = TileSandbox(reachable: false, memory: StubTileMemory(isShortOfMemory: true))
        let last = MKTileOverlayPath(x: (1 << 14) - 1, y: 5800, z: 14, contentScaleFactor: 2)
        let first = MKTileOverlayPath(x: 0, y: 5800, z: 14, contentScaleFactor: 2)
        try Self.load([Self.key(last), Self.key(first), Self.key(Self.path)], into: stub)

        var screen = last.mapRect
        screen.size.width *= 2
        stub.cache.releaseDrawnTiles(outside: screen)

        #expect(stub.cache.memoryImage(forKey: Self.key(last)) != nil)
        #expect(stub.cache.memoryImage(forKey: Self.key(first)) != nil)
        #expect(stub.cache.memoryImage(forKey: Self.key(Self.path)) == nil)
    }

    @Test("a deletion takes the tiles the map is drawing with it")
    func deletionTakesDrawnTiles() async throws {
        let deletions: [@Sendable (TileCache, String) -> Void] = [
            { cache, _ in cache.removeAllTiles() },
            { cache, _ in cache.removeTiles(unclaimedBy: []) },
            { cache, key in cache.removeTiles(forKeys: [key]) },
        ]
        for delete in deletions {
            let (stub, near, _) = try Self.drawnTiles()
            await offMain { delete(stub.cache, near) }
            #expect(stub.cache.memoryImage(forKey: near) == nil)
        }
    }

    @Test("a tile past its age is not drawn from the hold either")
    func expiredTileIsNotDrawn() throws {
        let (stub, near, _) = try Self.drawnTiles()
        let pastItsAge = Date(timeIntervalSinceNow: TileCache.tileExpirationInterval + 60)

        #expect(stub.cache.memoryImage(forKey: near, referenceDate: pastItsAge) == nil)
        #expect(stub.cache.memoryImage(forKey: near) == nil, "and the lookup lets go of it")
    }
}
