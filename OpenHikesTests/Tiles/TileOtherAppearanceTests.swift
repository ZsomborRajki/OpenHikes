//
//  TileOtherAppearanceTests.swift
//  OpenHikesTests
//
//  A map that turns dark with the phone, out of signal, over ground the hiker
//  saved or browsed in light: that ground is drawn in light rather than not at
//  all, and only until the dark tile can be asked for.
//
//  `.serialized` for the reason `TileDurableCoverageTests` is.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tiles in the map's other appearance", .serialized)
struct TileOtherAppearanceTests {
    private static let tile = "14/8800/5700"
    private static let light = "osm/\(tile)"
    private static let dark = "osm_dark/\(tile)"
    private static let staleByDays: Double = 8

    private static func url() throws -> URL {
        try #require(URL(string: "https://tiles.example.invalid/dark/\(tile).png"))
    }

    @Test(
        "offline, a tile saved or browsed in the other colors is drawn, and written nowhere",
        arguments: [TileProvider.openStreetMap, .openHikesDark, .openHikesTerrain], [true, false]
    )
    func standsInOffline(heldMap: TileProvider, isSaved: Bool) async throws {
        let askedMap = try #require(TileProvider.otherAppearance(ofProviderID: heldMap.id))
        let held = "\(heldMap.id)/\(Self.tile)"
        let asked = "\(askedMap.id)/\(Self.tile)"
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        if isSaved { try stub.save(key: held) } else { try stub.browse(key: held) }

        let result = await stub.cache.loadTileResult(forKey: asked, url: try Self.url())

        #expect(result.disposition == .loaded)
        #expect(stub.cache.memoryImage(forKey: asked) != nil, "the draw pass paints from memory alone")
        #expect(!stub.isSaved(asked) && !stub.isBrowsed(asked), "or it would be filed as a tile of that map")
        #expect(StubTileProtocol.requestCount == 0)
    }

    @Test("a saved copy older than a week stands in too")
    func staleSavedCopyStandsIn() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try stub.place(in: stub.savedFile(for: Self.light), agedByDays: Self.staleByDays)

        #expect(await stub.cache.loadTile(forKey: Self.dark, url: try Self.url()) != nil)
        #expect(stub.isSaved(Self.light), "it is the hike's, and stays")
    }

    @Test("with nothing of that ground, or only another map's, the load is refused as before")
    func nothingToStandIn() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try stub.save(key: "osm_terrain/\(Self.tile)")
        try stub.save(key: "osm/14/8801/5700")

        let result = await stub.cache.loadTileResult(forKey: Self.dark, url: try Self.url())
        #expect(result.disposition == .suppressed)
    }

    @Test("the refresh of a stale copy of its own never puts the other colors over it")
    func ownStaleCopyIsKept() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try stub.place(in: stub.savedFile(for: Self.dark), agedByDays: Self.staleByDays)
        try stub.save(key: Self.light)

        let refreshed = await stub.cache.refreshStaleTileResult(forKey: Self.dark, url: try Self.url())
        #expect(refreshed.disposition == .suppressed)
    }

    @Test("back in signal, the stand-in stops answering, so the tile itself is asked for")
    func stopsAnsweringOnline() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try stub.save(key: Self.light)
        #expect(await stub.cache.loadTile(forKey: Self.dark, url: try Self.url()) != nil)

        stub.cache.setReachable(true)

        #expect(stub.cache.memoryImage(forKey: Self.dark) == nil)
    }

    @Test("with a request allowed, the other colors never stand in")
    func neverOnline() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        try stub.save(key: Self.light)

        let result = await stub.cache.loadStoredTileResult(forKey: Self.dark)
        #expect(result == nil, "only a request can answer")
    }
}
