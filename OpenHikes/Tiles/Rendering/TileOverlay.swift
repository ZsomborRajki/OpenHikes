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
/// `@unchecked` because of the superclass, not because of any state of its
/// own: `MKTileOverlay` is not declared `Sendable` by the SDK, while every
/// stored property below is an immutable `let`.
nonisolated final class TileOverlay: MKTileOverlay, @unchecked Sendable {
    /// The cache tiles are served from and filed into. Injectable so a test
    /// can hand over one wired to a stub transport and its own directories;
    /// the app always gets the shared one.
    let cache: TileCache

    /// Identifies the tile source, so cached tiles from different providers never
    /// collide.
    ///
    /// `let`, and taken in the initializer, because this type is
    /// `@unchecked Sendable` and this property is read off the main thread on
    /// every tile load (through ``cacheKey(for:)``, from ``cacheTile(at:)``'s
    /// background task). As a `var` it was safe only by convention — assigned
    /// once immediately after construction and never again — with nothing
    /// stopping a later change from mutating it after publication, which would
    /// be a silent data race *and* would start filing tiles under the wrong
    /// provider. Switching providers builds a new overlay anyway
    /// (`MapView.applyTileSource`), so there was never a reason for it to move.
    let providerID: String

    /// Where a drawn tile is offered for auto-save. Injectable alongside
    /// ``cache`` so a test's overlay can't claim tiles for whatever hike the
    /// app's singleton happens to have active.
    let autoSaveStore: AutoSaveTileStore

    init(
        providerID: String,
        urlTemplate: String?,
        cache: TileCache = .shared,
        autoSaveStore: AutoSaveTileStore = .shared
    ) {
        self.providerID = providerID
        self.cache = cache
        self.autoSaveStore = autoSaveStore
        super.init(urlTemplate: urlTemplate)
    }

    /// Synchronous cache hit, or nil. Used by the renderer's draw pass.
    func cachedImage(at path: MKTileOverlayPath) -> TileImage? {
        cache.memoryImage(forKey: cacheKey(for: path))
    }

    /// Offers a tile the draw pass found in memory to auto-save, which no
    /// load does: the hiker may have browsed it before auto-save took the
    /// hike on. One lock, and never the disk, so the draw pass may call it —
    /// see ``AutoSaveTileStore/offerTileDrawnFromMemory(z:x:y:key:)``.
    func offerTileDrawnFromMemory(at path: MKTileOverlayPath) {
        autoSaveStore.offerTileDrawnFromMemory(z: path.z, x: path.x, y: path.y) { cacheKey(for: path) }
    }

    /// Asynchronously ensures the tile is cached (network if needed), keeping
    /// policy suppression distinct from a failed request for renderer backoff.
    func cacheTile(at path: MKTileOverlayPath) async -> TileLoadDisposition {
        let key = cacheKey(for: path)
        let result = await cache.loadTileResult(forKey: key, url: url(forTilePath: path))
        return offerToAutoSave(result, key: key, path: path)
    }

    /// The tile from memory or from a current copy on disk, or saved coverage
    /// past its age, which comes back `.stale`: in memory and drawn as it is,
    /// its refresh left to ``refreshStaleTile(at:)``. `nil` when only a
    /// request can answer, which only ``cacheTile(at:)`` makes.
    ///
    /// What the renderer asks before it waits for a ``TileLoadGate`` slot, so
    /// that a tile already on disk, however old, is not held up behind
    /// requests for the tiles around it; see ``CachingTileOverlayRenderer``.
    func loadStoredTile(at path: MKTileOverlayPath) async -> TileLoadDisposition? {
        let key = cacheKey(for: path)
        guard let result = await cache.loadStoredTileResult(forKey: key) else { return nil }
        return offerToAutoSave(result, key: key, path: path)
    }

    /// Asks a server for a fresh copy of saved coverage that
    /// ``loadStoredTile(at:)`` came back with `.stale`, and says what the
    /// request came to. The saved copy stays drawn unless this is `.loaded`.
    /// The renderer calls it under a ``TileLoadGate`` slot, as it does
    /// ``cacheTile(at:)``.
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

        // Opportunistically keep tiles the user actually views — never a
        // synthetic prefetch, just what MapKit already asked for. Runs for
        // every provider: it's how OSM (which disallows bulk downloading)
        // saves anything at all, and it also fills gaps a bulk download left
        // (e.g. an area zoomed into that the bulk pass didn't cover) for
        // providers that support both. Takes only the key: the tile's bytes are
        // in the cache the load that found it just populated, and get moved,
        // not re-encoded.
        autoSaveStore.considerPersisting(key: key, z: path.z, x: path.x, y: path.y)
        return result.disposition
    }

    /// When the tile server last said this tile may be asked for again, if it
    /// said anything and that moment has not passed.
    ///
    /// A separate call rather than part of ``cacheTile(at:)``'s result,
    /// because the two are keyed differently: the renderer's failure log is
    /// keyed by tile path while the cache files advice under the URL it
    /// refused, and this is the only type that knows both.
    func retryDeadline(at path: MKTileOverlayPath) -> ContinuousClock.Instant? {
        cache.retryDeadline(forKey: cacheKey(for: path), url: url(forTilePath: path))
    }

    /// Tells the cache which tiles a draw call painted, or would have had
    /// they been in memory, so the memory tier is sized to hold them all
    /// (``TileCache/noteDrawn(_:at:)``).
    ///
    /// A path past ``maximumZ`` is painted from its ancestor there, and that
    /// is the tile held for it, so that is the one counted: sixteen screen
    /// tiles cropped from one are one tile in memory.
    func noteDrawn(_ paths: [MKTileOverlayPath]) {
        let maximumZ = maximumZ
        cache.noteDrawn(paths.map { cacheKey(for: $0.z > maximumZ ? $0.ancestor(atZoom: maximumZ) : $0) })
    }

    /// Provider-namespaced cache key, so switching providers doesn't reuse tiles.
    ///
    /// Reads no `contentScaleFactor`: see ``TileCacheKey`` for why a tile's
    /// identity stops at provider and z/x/y.
    private func cacheKey(for path: MKTileOverlayPath) -> String {
        TileCacheKey.namespaced(
            providerID: providerID,
            z: path.z,
            x: path.x,
            y: path.y
        )
    }
}

nonisolated extension MKTileOverlayPath {
    /// Stable string key (MKTileOverlayPath isn't Hashable).
    ///
    /// Two paths differing only in `contentScaleFactor` share a key, which is
    /// the point — they name the same tile at the same URL. See
    /// ``TileCacheKey``.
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
