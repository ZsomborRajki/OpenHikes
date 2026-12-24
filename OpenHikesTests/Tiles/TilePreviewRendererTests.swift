//
//  TilePreviewRendererTests.swift
//  OpenHikesTests
//
//  A map card on *Map Modes*: four tiles from the cache in one square, or
//  nothing at all, and Apple's maps by a snapshot. No test reaches MapKit's
//  snapshotter, which asks Apple's servers.
//

import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("Map card drawing")
@MainActor
struct TilePreviewRendererTests {
    private let frame = TilePreviewFrame(around: TilePreviewFrame.fallbackCoordinate)
    private let source = TilePreviewSource(.openStreetMap)

    /// What the map already drew is what the card shows: every tile is a
    /// cache hit here, and the sandbox is offline so nothing else could be.
    @Test("four cached tiles make a square twice a tile wide")
    func cachedBlockComposites() async throws {
        let sandbox = TileSandbox(reachable: false)
        for tile in frame.tiles {
            try sandbox.browse(key: try #require(source.cacheKey(for: tile)))
        }

        let image = try #require(await TilePreviewRenderer.composite(source, in: frame, cache: sandbox.cache))
        let tile = try #require(Fixture.tileImage().flatMap { UIImage(data: $0.pngData() ?? Data()) })
        let tileSide = tile.size.width * tile.scale
        #expect(image.size.width * image.scale == 2 * tileSide)
        #expect(image.size.height * image.scale == 2 * tileSide)
    }

    /// Offline with one tile missing: no card, rather than three quarters of one.
    @Test("a block missing a tile draws nothing")
    func partialBlockIsNil() async throws {
        let sandbox = TileSandbox(reachable: false)
        for tile in frame.tiles.dropLast() {
            try sandbox.browse(key: try #require(source.cacheKey(for: tile)))
        }

        #expect(await TilePreviewRenderer.composite(source, in: frame, cache: sandbox.cache) == nil)
    }

    /// Over a downloaded area with no signal the cache gives a terrain tile out
    /// without its relief, only for now: red here, and green once the signal
    /// is back.
    @Test("a card asked for again is drawn from the tiles the cache gives by then")
    func replacedTilesAreDrawn() async throws {
        let sandbox = TileSandbox(reachable: false, scripted: true)
        defer { sandbox.tearDown() }
        let renderer = Self.renderer(over: sandbox)
        let terrain = TilePreviewSource(.openHikesTerrain)
        let keys = try frame.tiles.map { try #require(terrain.cacheKey(for: $0)) }
        let flat = Self.picture(.red)
        for key in keys {
            let token = sandbox.cache.takeToken(forKey: key)
            try #require(sandbox.cache.publishStaleCoverage(flat, forKey: key, token: token))
        }
        let first = await renderer.image(for: terrain, in: frame, style: .light, side: 84)
        #expect(try VectorTileFixture.image(first, has: "#FF0000"))

        sandbox.cache.setReachable(true)
        for key in keys { try sandbox.browse(key: key) }
        let second = await renderer.image(for: terrain, in: frame, style: .light, side: 84)

        #expect(try VectorTileFixture.image(second, has: "#00FF00"))
        #expect(try !VectorTileFixture.image(second, has: "#FF0000"))
        #expect(renderer.lastImage(for: terrain, in: frame, style: .light, side: 84) === second)
    }

    @Test(
        "a card is drawn though the hiker deletes other tiles as its own are fetched, and not without one of them",
        arguments: [false, true]
    )
    func deletionDuringTheRequests(takesATile: Bool) async throws {
        let sandbox = TileSandbox(scripted: true)
        defer { sandbox.tearDown() }
        let cache = sandbox.cache
        let keys = try frame.tiles.map { try #require(source.cacheKey(for: $0)) }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let card = Task { await TilePreviewRenderer.composite(source, in: frame, cache: cache) }
        await StubTileProtocol.waitForRequest(count: keys.count)

        await offMain { cache.removeTiles(forKeys: takesATile ? [keys[0]] : ["osm/14/1/1@2.0"]) }
        StubTileProtocol.releaseResponses()

        #expect((await card.value == nil) == takesATile)
        #expect(keys.map(sandbox.isBrowsed) == keys.map { !takesATile || $0 != keys[0] })
    }

    @Test("a card whose tiles are gone is shown as it was last drawn")
    func lastCardStands() async throws {
        let sandbox = TileSandbox(reachable: false)
        let renderer = Self.renderer(over: sandbox)
        for tile in frame.tiles {
            try sandbox.browse(key: try #require(source.cacheKey(for: tile)))
        }
        #expect(renderer.lastImage(for: source, in: frame, style: .light, side: 84) == nil)
        let drawn = try #require(await renderer.image(for: source, in: frame, style: .light, side: 84))

        let cache = sandbox.cache
        await offMain { cache.removeAllTiles() }

        #expect(renderer.lastImage(for: source, in: frame, style: .dark, side: 84) === drawn)
        #expect(await renderer.image(for: source, in: frame, style: .dark, side: 84) === drawn)
    }

    @Test("a snapshot of Apple's map is taken once for a card's size and appearance")
    func snapshotsAreKept() async {
        var taken = 0
        let renderer = Self.renderer(over: TileSandbox(reachable: false)) {
            taken += 1
            return Self.picture(.blue)
        }
        func card(side: CGFloat, _ style: UIUserInterfaceStyle) async -> UIImage? {
            await renderer.image(for: TilePreviewSource(.appleMaps), in: frame, style: style, side: side)
        }

        let first = await card(side: 84, .light)
        #expect(await card(side: 84, .light) === first)
        #expect(first != nil && taken == 1)

        _ = await card(side: 120, .light)
        #expect(taken == 2, "one taken for a smaller card would be stretched")
        _ = await card(side: 120, .dark)
        #expect(taken == 3)
    }

    private static func renderer(
        over sandbox: TileSandbox,
        snapshot: @escaping () -> UIImage? = { nil }
    ) -> TilePreviewRenderer {
        TilePreviewRenderer(cache: sandbox.cache) { _, _, _, _ in snapshot() }
    }

    private static func picture(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 1, height: 1)
        return UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
