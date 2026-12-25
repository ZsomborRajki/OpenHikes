//
//  MapCoordinatorLifecycleTests+DrawnTiles.swift
//  OpenHikesTests
//
//  When the map lets go of the tiles it holds on a device that is short of
//  memory.
//

#if os(iOS)
import Foundation
import MapKit
@testable import OpenHikes
import Testing
import UIKit

extension MapCoordinatorLifecycleTests {
    /// A coordinator whose map shows one of two tiles it is drawing, in a
    /// memory tier that keeps neither.
    private struct TiledMap {
        static let shown = MKTileOverlayPath(x: 16, y: 16, z: 5, contentScaleFactor: 2)
        static let elsewhere = MKTileOverlayPath(x: 2, y: 2, z: 5, contentScaleFactor: 2)

        let coordinator = MapView.Coordinator()
        let map = MapCoordinatorLifecycleTests.makeMap()
        let sandbox = TileSandbox(reachable: false, memory: StubTileMemory(isShortOfMemory: true))
        let overlay: TileOverlay

        init() throws {
            overlay = TileOverlay(
                providerID: TileProvider.openStreetMapRaster.id,
                cache: sandbox.cache,
                autoSaveStore: sandbox.store
            )
            coordinator.map = map
            coordinator.tileOverlay = overlay
            coordinator.observeRecordingTrace(RecordingTrace(), on: map)
            map.setVisibleMapRect(Self.shown.mapRect, animated: false)
            try draw()
        }

        func draw() throws {
            overlay.noteDrawn([Self.shown, Self.elsewhere])
            let tile = try #require(Fixture.tileImage())
            for path in [Self.shown, Self.elsewhere] {
                let key = overlay.cacheKey(for: path)
                sandbox.cache.cacheInMemory(tile, storedAt: Date(), forKey: key, mapRound: sandbox.cache.mapRound)
            }
        }

        func holds(_ path: MKTileOverlayPath) -> Bool { overlay.cachedImage(at: path) != nil }
    }

    /// MapKit goes on drawing there, a few times a second, and a tile it
    /// misses would be loaded again each time.
    @Test("leaving the front lets go of the tiles, and holds one that is drawn there")
    func backgroundLetsGoOfDrawnTiles() async throws {
        let tiled = try TiledMap()
        defer {
            Self.restoreForeground()
            Self.detach(tiled.map)
        }
        #expect(tiled.holds(TiledMap.shown), "precondition: the map is drawing it")

        await Self.post(lifecycle: UIApplication.didEnterBackgroundNotification)
        #expect(!tiled.holds(TiledMap.shown))

        try tiled.draw()
        #expect(tiled.holds(TiledMap.shown))
    }

    @Test("a memory warning lets go of the tiles that are not on the map's screen")
    func memoryWarningLetsGoOfTilesOffTheScreen() async throws {
        let tiled = try TiledMap()
        defer { Self.detach(tiled.map) }
        #expect(tiled.holds(TiledMap.elsewhere), "precondition: the map is drawing it")

        await Self.post(lifecycle: UIApplication.didReceiveMemoryWarningNotification)

        #expect(tiled.holds(TiledMap.shown))
        #expect(!tiled.holds(TiledMap.elsewhere))
    }
}
#endif
