//
//  TileStandInTests.swift
//  OpenHikesTests
//
//  A map that turned dark with the phone, out of signal, over ground the hiker
//  has only in light. It is drawn in light until the dark tile can be asked
//  for, and never filed as a dark one. What was painted is read off the canvas,
//  because a stand-in leaves no other trace of being drawn.
//
//  Where a request matters, the map is the light one over ground held in dark:
//  with no tile server, as here, a dark map asks nobody.
//
//  Serialized for the reason `TileRendererSavedTileTests` is.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

@Suite("Tile stand-ins", .serialized, .timeLimit(.minutes(1)))
struct TileStandInTests {
    /// Where the light tile is when the map turns dark.
    nonisolated enum Holding: CaseIterable, Sendable {
        case browsed
        /// A provisional tile, say, which is on no disk.
        case memoryAlone
        case saved
        case savedPastItsAge
    }

    private static let path = MKTileOverlayPath(x: 8800, y: 5700, z: 14, contentScaleFactor: 2)
    private static let staleByDays: Double = 8

    private static func key(_ provider: TileProvider, at path: MKTileOverlayPath = path) -> String {
        TileCacheKey.namespaced(providerID: provider.id, z: path.z, x: path.x, y: path.y)
    }

    private static func renderer(
        of provider: TileProvider,
        on stub: TileSandbox,
        gate: TileLoadGate = TileLoadGate(),
        maximumZ: Int? = nil
    ) -> CachingTileOverlayRenderer {
        let overlay = TileOverlay(
            providerID: provider.id,
            urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
            cache: stub.cache,
            autoSaveStore: stub.store
        )
        if let maximumZ { overlay.maximumZ = maximumZ }
        return CachingTileOverlayRenderer(overlay: overlay, gate: gate)
    }

    /// Runs the draw pass over one tile, and says whether it painted.
    @discardableResult private static func paints(
        _ renderer: CachingTileOverlayRenderer,
        at path: MKTileOverlayPath = path
    ) throws -> Bool {
        let side = 4
        let mapRect = path.mapRect
        let context = try #require(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.scaleBy(x: Double(side) / mapRect.width, y: Double(side) / mapRect.height)
        context.translateBy(x: -mapRect.minX, y: -mapRect.minY)
        renderer.draw(mapRect, zoomScale: MKZoomScale(256 / mapRect.width), in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return pixels[side * side * 4 / 2 + 3] > 0
    }

    private static func put(_ holding: Holding, key: String, in stub: TileSandbox) throws {
        switch holding {
        case .browsed: try stub.browse(key: key)
        case .memoryAlone:
            stub.cache.cacheInMemory(try #require(Fixture.tileImage()), storedAt: Date(), forKey: key)
        case .saved: try stub.save(key: key)
        case .savedPastItsAge: try stub.place(in: stub.savedFile(for: key), agedByDays: staleByDays)
        }
    }

    @Test(
        "offline, ground held in the map's other colors is drawn in them",
        arguments: [TileProvider.openStreetMap, .openHikesDark, .openHikesTerrain, .openHikesTerrainDark],
        Holding.allCases
    )
    func drawsTheOtherColors(held: TileProvider, holding: Holding) async throws {
        let map = try #require(TileProvider.otherAppearance(ofProviderID: held.id))
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try Self.put(holding, key: Self.key(held), in: stub)
        let renderer = Self.renderer(of: map, on: stub)

        try Self.paints(renderer)
        await settleDelegateHop(until: "the stand-in is in memory and drawn again") {
            stub.cache.memoryImage(forKey: Self.key(held)) != nil && renderer.redrawCount(at: Self.path) > 0
        }

        #expect(try Self.paints(renderer))
        #expect(stub.cache.memoryImage(forKey: Self.key(map)) == nil, "or a preview would take it for the map's own")
        #expect(!stub.isSaved(Self.key(map)) && !stub.isBrowsed(Self.key(map)))
        #expect(StubTileProtocol.requestCount == 0)
    }

    @Test("online, the other colors are never drawn, in memory or not")
    func neverOnline() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        try Self.put(.memoryAlone, key: Self.key(.openHikesDark), in: stub)
        let gate = TileLoadGate()
        let renderer = Self.renderer(of: .openStreetMap, on: stub, gate: gate)

        #expect(try !Self.paints(renderer))

        await settleDelegateHop(until: "the map's own tile is asked for") { StubTileProtocol.requestCount == 1 }
        #expect(try !Self.paints(renderer), "nor while it is on its way")
        StubTileProtocol.releaseResponses()
        await settleDelegateHop(until: "the load gives its slot back") { await gate.testState.active == 0 }
    }

    @Test("back in signal, the stand-in goes at once, and what the disk lacked is looked for again")
    func goesOnReconnect() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try Self.put(.memoryAlone, key: Self.key(.openHikesDark), in: stub)
        let gate = TileLoadGate()
        let renderer = Self.renderer(of: .openStreetMap, on: stub, gate: gate)
        #expect(try Self.paints(renderer))
        await settleDelegateHop(until: "the refused load has been recorded") { renderer.skipCounts.suppressed == 1 }

        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        stub.cache.setReachable(true)

        #expect(try !Self.paints(renderer))
        await settleDelegateHop(until: "the renderer has heard of the signal") { renderer.skipCounts.suppressed == 0 }
        StubTileProtocol.releaseResponses()
        await settleDelegateHop(until: "no load holds a slot") { await gate.testState.active == 0 }
    }

    /// Requests stalled from before the signal went hold every slot.
    @Test("a stand-in never waits for a request's slot")
    func skipsTheQueue() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let gate = TileLoadGate()
        let renderer = Self.renderer(of: .openStreetMap, on: stub, gate: gate)
        let slots = await gate.budget
        for column in 1...slots {
            renderer.loadTileForTesting(
                at: MKTileOverlayPath(x: Self.path.x + column, y: Self.path.y, z: Self.path.z, contentScaleFactor: 2)
            )
        }
        await settleDelegateHop(until: "a request on the wire in every slot") {
            StubTileProtocol.requestCount == slots
        }
        try Self.put(.saved, key: Self.key(.openHikesDark), in: stub)
        stub.cache.setReachable(false)

        try Self.paints(renderer)
        await settleDelegateHop(until: "the stand-in is drawn again") { renderer.redrawCount(at: Self.path) > 0 }

        #expect(try Self.paints(renderer))
        #expect(await gate.testState.active == slots, "the requests still hold every slot")
        StubTileProtocol.releaseResponses()
        await settleDelegateHop(until: "no load holds a slot") { await gate.testState.active == 0 }
    }

    @Test("a request that fails as the signal goes leaves a stand-in, with nobody moving the map", arguments: [
        Holding.saved, .memoryAlone,
    ])
    func failedRequestIsStoodInFor(holding: Holding) async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: StubTileProtocol.Response(statusCode: 500, data: Data()))
        StubTileProtocol.holdResponses()
        try Self.put(holding, key: Self.key(.openHikesDark), in: stub)
        let renderer = Self.renderer(of: .openStreetMap, on: stub)
        try Self.paints(renderer)
        await settleDelegateHop(until: "the map's own tile is asked for") { StubTileProtocol.requestCount == 1 }

        stub.cache.setReachable(false)
        StubTileProtocol.releaseResponses()
        await settleDelegateHop(until: "the map is drawn again") { renderer.redrawCount(at: Self.path) > 0 }

        #expect(renderer.skipCounts.failed == 1, "precondition: the tile itself is backing off")
        #expect(try Self.paints(renderer))
    }

    @Test("a saved tile of the map's own that will not open is stood in for")
    func unreadableOwnCopy() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        let own = stub.savedFile(for: Self.key(.openHikesDark))
        try stub.place(in: own, agedByDays: Self.staleByDays)
        try Data("not a tile".utf8).write(to: own)
        try stub.save(key: Self.key(.openStreetMap))
        let renderer = Self.renderer(of: .openHikesDark, on: stub)

        try Self.paints(renderer)
        await settleDelegateHop(until: "the stand-in is drawn again") { renderer.redrawCount(at: Self.path) > 0 }
        #expect(try Self.paints(renderer))
    }

    /// Four levels past the deepest tile there is, every square is a crop of
    /// one ancestor.
    @Test("past the deepest level, the stand-in is that level's tile")
    func overzoomed() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        let deep = MKTileOverlayPath(
            x: Self.path.x * 16, y: Self.path.y * 16, z: Self.path.z + 4, contentScaleFactor: 2
        )
        try stub.save(key: Self.key(.openStreetMap))
        let renderer = Self.renderer(of: .openHikesDark, on: stub, maximumZ: Self.path.z)

        try Self.paints(renderer, at: deep)
        await settleDelegateHop(until: "the stand-in is drawn again") { renderer.redrawCount(at: Self.path) > 0 }
        #expect(try Self.paints(renderer, at: deep))
    }

    @Test("ground held in neither is looked for once, and another map's tile is no stand-in")
    func nothingHeld() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try stub.save(key: Self.key(.openHikesTerrain))
        let renderer = Self.renderer(of: .openHikesDark, on: stub)

        try Self.paints(renderer)
        await settleDelegateHop(until: "the refused load has been recorded") { renderer.skipCounts.suppressed == 1 }
        await settleDelegateHop(until: "the search has ended") { renderer.absentStandInCount == 1 }

        #expect(try !Self.paints(renderer))
        #expect(renderer.redrawCount(at: Self.path) == 0, "a redraw would only look again")
    }

    /// The card would show light ground under the dark map's name, and keep it.
    @Test("a card on Map Modes never shows the other colors")
    func previewsAreTheMapsOwn() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        let frame = TilePreviewFrame(around: TilePreviewFrame.fallbackCoordinate)
        let dark = TilePreviewSource(.openHikesDark)
        let light = TilePreviewSource(.openStreetMap)
        let renderer = Self.renderer(of: .openHikesDark, on: stub)
        for tile in frame.tiles {
            try stub.browse(key: try #require(light.cacheKey(for: tile)))
            let ground = MKTileOverlayPath(x: tile.x, y: tile.y, z: tile.z, contentScaleFactor: 2)
            try Self.paints(renderer, at: ground)
            await settleDelegateHop(until: "the map stands in for it") { renderer.redrawCount(at: ground) > 0 }
        }

        #expect(await TilePreviewRenderer.composite(dark, in: frame, cache: stub.cache) == nil)
    }
}
