//
//  TileOverlay.swift
//  OpenHikes
//
//  An MKTileOverlay backed by TileCache, plus tile-path math used for overzoom.
//

import Foundation
import MapKit

/// Raster tile overlay for the selected provider, served through ``TileCache``.
///
/// `@unchecked` only because MapKit does not declare `MKTileOverlay`
/// `Sendable`: every stored property below is an immutable `let`, and has to
/// stay one, because loads read them off the main thread.
nonisolated final class TileOverlay: MKTileOverlay, @unchecked Sendable {
    /// The cache tiles are served from and filed into, the shared one unless a
    /// test hands over its own.
    let cache: TileCache

    /// The tile source, part of every cache key, so tiles from different
    /// providers never collide.
    let providerID: String

    /// The provider that draws this map in its other colors, if one does: see
    /// ``drawsStandIns``.
    let otherAppearanceID: String?

    /// Where a drawn tile is offered for auto-save. A test hands over its own,
    /// or its tiles are claimed for the hike the app has active.
    let autoSaveStore: AutoSaveTileStore

    init(
        providerID: String,
        urlTemplate: String?,
        cache: TileCache = .shared,
        autoSaveStore: AutoSaveTileStore = .shared
    ) {
        self.providerID = providerID
        otherAppearanceID = TileProvider.otherAppearance(ofProviderID: providerID)?.id
        self.cache = cache
        self.autoSaveStore = autoSaveStore
        super.init(urlTemplate: urlTemplate)
    }

    /// Synchronous memory hit, or nil. Used by the renderer's draw pass.
    func cachedImage(at path: MKTileOverlayPath) -> TileImage? {
        cache.memoryImage(forKey: cacheKey(for: path))
    }

    /// Offers a tile the draw pass found in memory to auto-save, which no load
    /// does: the hiker may have browsed it before auto-save took the hike on.
    /// One lock and never the disk, so the draw pass may call it.
    func offerTileDrawnFromMemory(at path: MKTileOverlayPath) {
        autoSaveStore.offerTileDrawnFromMemory(z: path.z, x: path.x, y: path.y) { cacheKey(for: path) }
    }

    /// Loads the tile, from the network if needed. A load the policy refused
    /// comes back apart from a failed one, for the renderer's backoff.
    func cacheTile(at path: MKTileOverlayPath) async -> TileLoadDisposition {
        let key = cacheKey(for: path)
        let result = await cache.loadTileResult(forKey: key, url: url(forTilePath: path))
        return offerToAutoSave(result, key: key, path: path)
    }

    /// The tile from memory or disk, or `nil` when only a request can answer.
    /// Saved coverage past its age comes back `.stale`: in memory, its refresh
    /// left to ``refreshStaleTile(at:)``. The renderer asks this before it
    /// waits for a ``TileLoadGate`` slot.
    func loadStoredTile(at path: MKTileOverlayPath) async -> TileLoadDisposition? {
        let key = cacheKey(for: path)
        guard let result = await cache.loadStoredTileResult(forKey: key) else { return nil }
        return offerToAutoSave(result, key: key, path: path)
    }

    /// Asks a server for a fresh copy of saved coverage that came back
    /// `.stale`. The saved copy stays drawn unless this is `.loaded`.
    func refreshStaleTile(at path: MKTileOverlayPath) async -> TileLoadDisposition {
        let key = cacheKey(for: path)
        let result = await cache.refreshStaleTileResult(forKey: key, url: url(forTilePath: path))
        return offerToAutoSave(result, key: key, path: path)
    }

    private func offerToAutoSave(
        _ result: TileLoadResult,
        key: String,
        path: MKTileOverlayPath
    ) -> TileLoadDisposition {
        guard result.image != nil else { return result.disposition }

        // For every provider, and only tiles MapKit asked for.
        autoSaveStore.considerPersisting(key: key, z: path.z, x: path.x, y: path.y)
        return result.disposition
    }

    /// When the tile server last said this tile may be asked for again, if that
    /// moment has not passed. Apart from ``cacheTile(at:)``'s result, because
    /// the renderer's log is keyed by tile path and the cache's advice by URL,
    /// and only this type knows both.
    func retryDeadline(at path: MKTileOverlayPath) -> ContinuousClock.Instant? {
        cache.retryDeadline(forKey: cacheKey(for: path), url: url(forTilePath: path))
    }

    /// Tells the cache which tiles a draw painted, or would have had they been
    /// in memory, so the memory tier holds them all. A path past ``maximumZ``
    /// counts as its ancestor there, which is the tile in memory.
    func noteDrawn(_ paths: [MKTileOverlayPath]) {
        cache.noteDrawn(paths.map { cacheKey(for: source(of: $0)) })
    }

    /// The tile `path` is drawn from: itself, or past ``maximumZ`` its ancestor
    /// there.
    func source(of path: MKTileOverlayPath) -> MKTileOverlayPath {
        path.z > maximumZ ? path.ancestor(atZoom: maximumZ) : path
    }

    /// Provider-namespaced cache key, without `contentScaleFactor`: see
    /// ``TileCacheKey``.
    func cacheKey(for path: MKTileOverlayPath) -> String {
        TileCacheKey.namespaced(
            providerID: providerID,
            z: path.z,
            x: path.x,
            y: path.y
        )
    }
}

nonisolated extension MKTileOverlayPath {
    /// Stable string key (MKTileOverlayPath isn't Hashable), without
    /// `contentScaleFactor`: see ``TileCacheKey``.
    var cacheKey: String {
        TileCacheKey.path(
            z: z,
            x: x,
            y: y
        )
    }

    /// The tile one zoom level out that contains this one.
    var parent: MKTileOverlayPath {
        MKTileOverlayPath(x: x / 2, y: y / 2, z: z - 1, contentScaleFactor: contentScaleFactor)
    }

    /// Walks up to the tile at `targetZoom` that contains this one.
    func ancestor(atZoom targetZoom: Int) -> MKTileOverlayPath {
        var path = self
        while path.z > targetZoom { path = path.parent }
        return path
    }

    /// The ground this tile covers, and with it every tile cropped from it.
    var mapRect: MKMapRect {
        SlippyTileMath.mapRect(z: z, x: x, y: y)
    }
}
