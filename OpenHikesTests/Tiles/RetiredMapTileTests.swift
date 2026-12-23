//
//  RetiredMapTileTests.swift
//  OpenHikesTests
//
//  The launch sweep of a map the app no longer has. A hike goes on claiming
//  the tiles saved for it, and the cache trim spares whatever is claimed, so
//  nothing else would ever free them.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Saved tiles of a retired map")
struct RetiredMapTileTests {
    private let sandbox = TileSandbox()

    /// The three commercial maps earlier builds drew, and one whose name on
    /// disk begins as a current map's does.
    @Test("a retired map's saved tiles are removed", arguments: [
        "stadia_outdoors", "stadia_stamen_terrain", "thunderforest_outdoors", "osm_retired",
    ])
    func retiredTilesAreRemoved(id: String) async throws {
        let key = "\(id)/14/8723/5685"
        try sandbox.save(key: key)

        await sweep()

        #expect(!sandbox.isSaved(key))
    }

    /// The ids that begin alike among them: `osm` is the start of five.
    @Test("a map the app still has keeps its saved tiles", arguments: Fixture.rasterProviders)
    func currentTilesAreKept(provider: TileProvider) async throws {
        let key = "\(provider.id)/14/8723/5685"
        try sandbox.save(key: key)

        await sweep()

        #expect(sandbox.isSaved(key))
    }

    private func sweep() async {
        let cache = sandbox.cache
        await offMain { cache.removeTilesOfRetiredMaps() }
    }
}
