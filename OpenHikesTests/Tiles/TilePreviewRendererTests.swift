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
        let terrain = TilePreviewSource(.openHikesTerrain)
        let keys = try frame.tiles.map { try #require(terrain.cacheKey(for: $0)) }
        let flat = Self.picture(.red)
        for key in keys {
            let token = sandbox.cache.mutationToken(forKey: key)
            try #require(sandbox.cache.publishStaleCoverage(flat, forKey: key, token: token))
        }
        let first = await card(terrain, from: sandbox.cache)
        #expect(try VectorTileFixture.image(first, has: "#FF0000"))

        sandbox.cache.setReachable(true)
        for key in keys { try sandbox.browse(key: key) }
        let second = await card(terrain, from: sandbox.cache)

        #expect(try VectorTileFixture.image(second, has: "#00FF00"))
        #expect(try !VectorTileFixture.image(second, has: "#FF0000"))
    }

    @Test("a snapshot of Apple's map is taken once for a card's size and appearance")
    func snapshotsAreKept() async {
        let sandbox = TileSandbox(reachable: false)
        var taken = 0
        func card(side: CGFloat, _ style: UIUserInterfaceStyle) async -> UIImage? {
            await TilePreviewRenderer.image(
                for: TilePreviewSource(.appleMaps), in: frame, style: style, side: side, cache: sandbox.cache
            ) { _, _, _, _ in
                taken += 1
                return Self.picture(.blue)
            }
        }

        let first = await card(side: 84, .light)
        #expect(await card(side: 84, .light) === first)
        #expect(first != nil && taken == 1)

        _ = await card(side: 120, .light)
        #expect(taken == 2, "one taken for a smaller card would be stretched")
        _ = await card(side: 120, .dark)
        #expect(taken == 3)
    }

    private func card(_ source: TilePreviewSource, from cache: TileCache) async -> UIImage? {
        await TilePreviewRenderer.image(for: source, in: frame, style: .light, side: 84, cache: cache)
    }

    private static func picture(_ color: UIColor) -> UIImage {
        let size = CGSize(width: 1, height: 1)
        return UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
