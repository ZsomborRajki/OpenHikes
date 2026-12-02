//
//  VectorTileClient.swift
//  OpenHikes
//
//  Turns a cache key into a drawn tile, for the providers that have a
//  ``VectorTileSource``: the archive tile off the OpenHikes tile server, drawn
//  by ``VectorTileRasterizer``, as PNG bytes the cache files like any tile.
//
//  ``Drawing/fallBack`` is the fallback, never a blank tile. ``TileCache``
//  goes on to the provider's raster template, tile.openstreetmap.org for
//  OpenStreetMap, so a hiker sees the old map where the new one cannot be
//  drawn. That covers three cases:
//  - the server is down or failing: a transport error, a timeout, a 5xx or
//    a 429. The archive that failed is then passed over for
//    ``failurePause``, or for as long as its `Retry-After` asks where
//    ``RetryAfterHeader`` honors one, so a screenful of tiles does not each
//    wait on it before falling back. That archive alone: the extras failing
//    leave the basemap asked.
//  - the archive has no tile there.
//  - the tile could not be read or drawn. Bytes that could not be read are
//    not kept, so the next tile that needs them asks for them again.
//
//  A saved copy is the exception to the first (``Drawing/unavailable``).
//  While the server is failing, the copy stays the tile, past its age or
//  drawn before a move or a launch in another language, and is drawn again
//  once the server can draw it: a raster tile would replace the hiker's
//  coverage for a week, in another look and with the local names.
//
//  A failure of the device's own connection is not the server's: no route,
//  cellular data off for the app. It pauses nothing and falls back to
//  nothing (``Drawing/offline``), because the raster template would fail the
//  same way, and a raster tile that came back would be filed for a week
//  among the drawn ones. A connection lost mid-request is either's: the
//  server may have dropped it, or the phone moved between networks. It is
//  asked again at once, as Apple advises for a request that can be repeated
//  (QA1941), and a second loss is the server's.
//
//  A tile deeper than the archive is drawn from the archive tile that
//  contains it, so the sixteen tiles of zoom 17 inside one of zoom 15 share
//  one request: archive tiles are kept here for a while, and so is an
//  archive's answer that it has nothing there, both drawn from even while
//  the archive is passed over, and a request already out for one is waited
//  on rather than made again.
//
//  Where the source has extras (``VectorTileSource/Extras``), their tile is
//  asked for beside the basemap's and drawn into it, unless the basemap's is
//  already known to fall back. The extras add to the map and are never its
//  reason to fall back: a tile they do not have adds nothing, and one the
//  server fails to give, or the device loses on the way, leaves the
//  basemap's as it is. That drawing is provisional
//  (``Drawing/provisional(_:)``): shown, never filed, and drawn again once
//  the extras can be asked for again, so an outage of a minute does not
//  leave a week of tiles without their gates and car parks.
//
//  Which archives those are is the tile server's manifest's to say
//  (``VectorTileArchives``), and an archive it no longer serves answers 410.
//  A tile that meets one waits while the manifest is read again and is drawn
//  from the archive it names now, rather than falling back: a 410 is a build
//  retired since the manifest was last read, not a server in trouble. Where
//  the manifest names nothing newer, the basemap's 410 falls back and the
//  extras' leaves the drawing provisional, as any refusal does. Where the
//  manifest could not be read, the basemap's 410 is the server failing.
//

import Foundation
import OrderedCollections
import os
import Synchronization

nonisolated final class VectorTileClient: Sendable {
    static let logger = Logger(subsystem: "OpenHikes", category: "VectorTiles")

    /// How long an archive is passed over after it fails, at the least.
    static let failurePause: Duration = .seconds(60)
    /// How long one request may take before it counts as the server failing:
    /// well under the session's own minute, because every tile waiting on
    /// this server is a tile not yet drawn from the fallback.
    static let requestTimeout: TimeInterval = 10
    /// Archive tiles kept in memory, as served, the extras' among them, with
    /// the tiles an archive answered it has nothing at. A zoom-15 tile is
    /// tens of kilobytes, so this is a few megabytes at most.
    static let keptArchiveTiles = 128

    /// What each provider is drawn from, which the tile server's manifest
    /// moves.
    let archives: VectorTileArchives
    /// Where the heights of a tile's ground are read, for the providers
    /// that draw their relief, or `nil` for a client that draws none.
    private let relief: ReliefSquares?
    private let session: URLSession
    private let language: String
    private let now: @Sendable () -> ContinuousClock.Instant
    private let state = Mutex(State())

    private struct State {
        /// Until when each archive is passed over, by its address.
        var pausedUntil: [URL: ContinuousClock.Instant] = [:]
        /// By the archive tile's address on the server: its bytes, or the
        /// archive's answer that it has nothing there (``Fetch/missing``).
        /// The one kept longest first, which goes first once more than
        /// ``VectorTileClient/keptArchiveTiles`` are kept.
        var kept: OrderedDictionary<URL, Fetch> = [:]
        var inFlight: [URL: Task<Fetch, Never>] = [:]
    }

    /// What the tile server made of one tile.
    enum Drawing: Sendable, Equatable {
        /// The tile, drawn, as PNG bytes.
        case png(Data)
        /// The tile drawn without the extras the server failed to give, or
        /// gave unreadable, or without the relief whose heights could not
        /// be had: drawn, and not to be kept as the tile.
        case provisional(Data)
        /// Not drawn: the provider's raster template is asked instead.
        case fallBack
        /// Not drawn, because the server is failing or its archive is passed
        /// over after a failure: the raster template stands in, except for a
        /// tile saved on the device, whose copy is kept as the tile instead.
        case unavailable
        /// The device reached no server, so the raster template is not asked
        /// either: the load fails, and is tried again as any failed load is.
        case offline
    }

    /// What one request for an archive tile came to.
    enum Fetch: Sendable, Equatable {
        case tile(Data)
        /// The archive has nothing there. Kept as a tile is, so the tiles
        /// that share it do not ask again; the fallback draws a basemap's.
        case missing
        /// The server refused this one tile: the fallback draws it, and the
        /// server is still asked for the next.
        case refused
        /// The server has no such archive any more. Neither kept nor a reason
        /// to pass the archive over: the manifest is read again instead.
        case retired
        /// The server is down or failing, and the archive is passed over for
        /// `pause`.
        case unavailable(pause: Duration)
        /// The device's own connection failed: nothing is learnt of the server.
        case offline
    }

    /// Where an archive tile is to be had.
    private enum Lookup {
        /// ``Fetch/tile(_:)`` or ``Fetch/missing``.
        case kept(Fetch)
        case fetching(Task<Fetch, Never>)
        case paused

        /// Whether this can still come to a tile: it is neither an archive
        /// passed over nor one that has answered it has nothing there.
        var mayBeATile: Bool {
            switch self {
            case .kept(.missing), .paused: false
            case .kept, .fetching: true
            }
        }
    }

    /// An archive tile's bytes, by the address they were served from.
    private struct Served {
        let url: URL
        let bytes: Data

        var archiveBytes: VectorTileRasterizer.ArchiveBytes {
            VectorTileRasterizer.ArchiveBytes(data: bytes, origin: url.absoluteString)
        }
    }

    /// - Parameters:
    ///   - archives: what each provider that is drawn from vector tiles is
    ///     drawn from.
    ///   - session: the cache's own, so the tile server is told who is asking
    ///     as every tile server is.
    ///   - relief: where the heights of a tile's ground are read.
    ///   - now: the clock ``failurePause`` is measured on, injected for tests.
    ///
    /// The names are drawn in the archives' language, which is what the
    /// cache's copies are kept current by (``VectorTileArchives/language``).
    init(
        archives: VectorTileArchives,
        session: URLSession,
        relief: ReliefSquares? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.archives = archives
        self.relief = relief
        self.session = session
        language = archives.language
        self.now = now
    }

    /// Whether `key` names a tile of a provider this client draws.
    func draws(_ key: String) -> Bool {
        TileCacheKey.named(key).map { archives.source(for: $0.providerID) != nil } ?? false
    }

    /// The tile `key` names, drawn, or what to do instead: ``Drawing/fallBack``
    /// when the provider has no vector source or the tile could not be drawn.
    ///
    /// `@concurrent`, because reading and drawing a tile is tens of
    /// milliseconds of work that must not land on whichever actor asked.
    @concurrent
    func drawing(forKey key: String) async -> Drawing {
        guard let named = TileCacheKey.named(key),
              let source = archives.source(for: named.providerID)
        else { return .fallBack }
        let target = VectorTileAddress(z: named.z, x: named.x, y: named.y)
        let dataTile = source.dataTile(for: target)
        // Both asked for before either is waited on, unless the basemap
        // already says it will fall back, which nothing the extras hold changes.
        let basemapURL = source.url(of: dataTile)
        let basemap = lookUp(basemapURL, in: source.archiveURL)
        var extras: (url: URL, lookup: Lookup)?
        if basemap.mayBeATile, let archive = source.extras?.archiveURL, let url = source.extrasURL(of: dataTile) {
            extras = (url, lookUp(url, in: archive))
        }
        switch await Self.result(of: basemap) {
        case let .tile(bytes):
            // Read before the extras are waited on: an unreadable basemap
            // falls back at once, whatever the extras hold or however long
            // they take.
            let served = Served(url: basemapURL, bytes: bytes)
            guard let tile = VectorTileRasterizer.archiveTile(served.archiveBytes, of: .basemap, language: language)
            else {
                forget(served)
                return .fallBack
            }
            // The heights, where the provider shades its relief: asked for
            // only now that there is a basemap to draw them into, and read
            // while the extras are waited on. Nothing stops a square once it
            // is asked for, and each is a hundred kilobytes, so a tile the
            // archive has nothing at, or a server that is failing, is not to
            // cost any.
            let heights = heights(under: target, providerID: named.providerID)
            // Whatever became of the extras, the basemap is drawn.
            let added = await extrasTile(extras)
            if added.isRetired, await archives.moved(from: source, for: named.providerID) {
                return await drawing(forKey: key)
            }
            return await draw(
                (tile, served),
                extras: added,
                heights: heights?.value,
                from: dataTile,
                as: Target(tile: target, key: key, providerID: named.providerID)
            )
        case .offline:
            return .offline
        case .retired:
            return await drawingAfterRetirement(forKey: key, of: source, providerID: named.providerID)
        case .unavailable, nil:
            #if DEBUG
            Self.logger.debug("Vector tile \(key, privacy: .public): archive failing, or passed over after a failure")
            #endif
            return .unavailable
        case .missing, .refused:
            return .fallBack
        }
    }

    /// The tile `key` names after the server answered that `source`'s
    /// basemap is gone: drawn again from the archive the manifest names now,
    /// once, because a move away from that one waits out a read just made.
    /// Where the manifest still names it, the raster template draws the
    /// tile; where it could not be read, the server is failing, and a saved
    /// copy stays the tile (``Drawing/unavailable``).
    private func drawingAfterRetirement(
        forKey key: String,
        of source: VectorTileSource,
        providerID: String
    ) async -> Drawing {
        if await archives.moved(from: source, for: providerID) { return await drawing(forKey: key) }
        return archives.lastReadFailed ? .unavailable : .fallBack
    }

    /// What a lookup came to, or `nil` where the archive is passed over.
    private static func result(of lookup: Lookup) async -> Fetch? {
        switch lookup {
        case let .kept(fetched): fetched
        case let .fetching(task): await task.value
        case .paused: nil
        }
    }

    /// The extras' tile to draw into the basemap's, as served, and whether
    /// the drawing has all of them: not where the server failed to give
    /// them, the device lost them, or the archive is passed over or gone,
    /// each of which the next request may put right. A tile they have
    /// nothing at, or a tile too wide for them, is complete.
    private func extrasTile(
        _ extras: (url: URL, lookup: Lookup)?
    ) async -> (served: Served?, isComplete: Bool, isRetired: Bool) {
        guard let extras else { return (nil, true, false) }
        switch await Self.result(of: extras.lookup) {
        case let .tile(bytes):
            return (Served(url: extras.url, bytes: bytes), true, false)
        case .missing:
            return (nil, true, false)
        case .retired:
            return (nil, false, true)
        case .refused, .unavailable, .offline, nil:
            return (nil, false, false)
        }
    }

    /// The read of the heights under `target`, begun, for a provider that
    /// draws its relief: `nil` for one that draws none, for a client with
    /// nowhere to read them, and for a tile too wide to be shaded.
    private func heights(
        under target: VectorTileAddress,
        providerID: String
    ) -> Task<ReliefSquares.Answer, Never>? {
        guard let relief, TileProvider.relief(forProviderID: providerID) != nil, ReliefSquares.shades(target)
        else { return nil }
        return Task { await relief.heights(under: target) }
    }

    /// The tile a drawing is of: its address, the key it is filed under and
    /// the provider whose map it is.
    private struct Target {
        let tile: VectorTileAddress
        let key: String
        let providerID: String
    }

    /// The basemap's tile, read from the bytes served, with the extras'
    /// merged into it, drawn as `target` by
    /// ``VectorTileRasterizer/png(basemap:extras:from:drawing:language:providerID:heights:)``.
    /// Extras it could not read are forgotten: an HTML page served as a
    /// tile, say, which the server may not send twice. They leave the
    /// drawing provisional, and so do heights that could not all be had: the
    /// tile is drawn with the relief of the squares that could, or none,
    /// and not kept as the tile.
    private func draw(
        _ basemap: (tile: MapboxVectorTile, served: Served),
        extras: (served: Served?, isComplete: Bool, isRetired: Bool),
        heights: ReliefSquares.Answer?,
        from dataTile: VectorTileAddress,
        as target: Target
    ) -> Drawing {
        var ground: ReliefHeights?
        var hasItsRelief = true
        switch heights {
        case let .heights(read):
            ground = read
        case let .unavailable(partial):
            ground = partial
            hasItsRelief = false
        case .unshaded, nil:
            break
        }
        let drawn = VectorTileRasterizer.png(
            basemap: basemap.tile,
            extras: extras.served?.archiveBytes,
            from: dataTile,
            drawing: target.tile,
            language: language,
            providerID: target.providerID,
            heights: ground
        )
        if drawn.extrasUnreadable, let served = extras.served { forget(served) }
        #if DEBUG
        let size = drawn.png?.count ?? 0
        let url = basemap.served.url
        let key = target.key
        Self.logger.debug("Drew tile \(key, privacy: .public) from \(url, privacy: .public) (\(size) bytes)")
        #endif
        guard let png = drawn.png else { return .fallBack }
        return extras.isComplete && !drawn.extrasUnreadable && hasItsRelief ? .png(png) : .provisional(png)
    }

    /// Whether `archive` is being passed over after a failure.
    func isPaused(_ archive: URL) -> Bool {
        let instant = now()
        return state.withLock { state in
            guard let until = state.pausedUntil[archive] else { return false }
            if instant < until { return true }
            state.pausedUntil[archive] = nil
            return false
        }
    }

    /// One tile of `archive`, by its address on the server: kept, already
    /// being fetched, or fetched now unless the archive is being passed over.
    private func lookUp(_ url: URL, in archive: URL) -> Lookup {
        let paused = isPaused(archive)
        return state.withLock { state -> Lookup in
            if let kept = state.kept[url] { return .kept(kept) }
            if let running = state.inFlight[url] { return .fetching(running) }
            if paused { return .paused }
            let task = Task { [weak self] () -> Fetch in
                guard let self else { return .refused }
                let fetched = await request(url)
                finish(url, in: archive, with: fetched)
                return fetched
            }
            state.inFlight[url] = task
            return .fetching(task)
        }
    }

    private func finish(_ url: URL, in archive: URL, with fetched: Fetch) {
        let instant = now()
        state.withLock { state in
            state.inFlight[url] = nil
            switch fetched {
            case .tile, .missing:
                // Kept again at the end, as the newest.
                state.kept.removeValue(forKey: url)
                state.kept[url] = fetched
                if state.kept.count > Self.keptArchiveTiles {
                    state.kept.removeFirst(state.kept.count - Self.keptArchiveTiles)
                }
            case let .unavailable(pause):
                // Two requests can fail together, and the one that comes back
                // last must not cut short the longer wait the first was told.
                state.pausedUntil[archive] = max(state.pausedUntil[archive] ?? instant, instant + pause)
            case .refused, .retired, .offline:
                break
            }
        }
    }

    /// Drops bytes that could not be read, so the next tile that needs them
    /// asks the server again rather than falling back for as long as they
    /// would be kept. Bytes fetched again since are left alone.
    private func forget(_ served: Served) {
        state.withLock { state in
            guard state.kept[served.url] == .tile(served.bytes) else { return }
            state.kept[served.url] = nil
        }
    }

    /// The archive tile at `url`, asked for again at once where the
    /// connection is lost mid-request: see the header.
    private func request(_ url: URL) async -> Fetch {
        let request = URLRequest(url: url, timeoutInterval: Self.requestTimeout)
        do {
            return try await response(to: request)
        } catch let lost as URLError where lost.code == .networkConnectionLost {
            #if DEBUG
            Self.logger.debug("Vector tile \(url, privacy: .public): connection lost, asking again")
            #endif
            do {
                return try await response(to: request)
            } catch {
                return Self.failure(error, for: url)
            }
        } catch {
            return Self.failure(error, for: url)
        }
    }

    private func response(to request: URLRequest) async throws -> Fetch {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return .unavailable(pause: Self.failurePause) }
        let fetched = Self.outcome(status: http.statusCode, data: data, retryAfter: RetryAfterHeader.delay(from: http))
        #if DEBUG
        if fetched != .tile(data), let url = request.url {
            Self.logger.error("Vector tile \(url, privacy: .public): HTTP \(http.statusCode, privacy: .public)")
        }
        #endif
        return fetched
    }

    /// A request that failed before any response, logged and read.
    private static func failure(_ error: any Error, for url: URL) -> Fetch {
        #if DEBUG
        let reason = error.localizedDescription
        logger.error("Vector tile \(url, privacy: .public) failed: \(reason, privacy: .public)")
        #endif
        return outcome(of: error)
    }

    /// A request that failed before any response, read as the server's
    /// failure or the device's.
    static func outcome(of error: any Error) -> Fetch {
        guard let failure = error as? URLError, deviceFailures.contains(failure.code) else {
            return .unavailable(pause: failurePause)
        }
        return .offline
    }

    /// The failures of the device's own connection: no route at all, and
    /// cellular data refused to the app, abroad or during a call. A timeout
    /// is not among them, because a server that hangs times out too, and nor
    /// is a connection lost mid-request, because a server can drop one.
    private static let deviceFailures: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    ]

    /// A response read as the server's health and the tile's: a tile, a tile
    /// the archive does not have, an archive the server no longer has, one
    /// refused, or a server to pass over, for ``failurePause`` or the longer
    /// `retryAfter` it asked for.
    static func outcome(status: Int, data: Data, retryAfter: Duration? = nil) -> Fetch {
        if status == httpOK, !data.isEmpty { return .tile(data) }
        if httpNothingThere.contains(status) { return .missing }
        if status == httpGone { return .retired }
        if status == httpTooManyRequests || httpServerErrors.contains(status) {
            return .unavailable(pause: max(failurePause, retryAfter ?? .zero))
        }
        return .refused
    }

    private static let httpOK = 200
    /// How the OpenHikes tile server says an archive has nothing at a tile:
    /// a 204 inside the archive's zooms, a 404 outside them, and an empty 200
    /// as another server might.
    private static let httpNothingThere: Set<Int> = [httpOK, httpNoContent, httpNotFound]
    private static let httpNoContent = 204
    private static let httpNotFound = 404
    /// How the OpenHikes tile server says it has no archive of that name.
    private static let httpGone = 410
    private static let httpTooManyRequests = 429
    private static let httpServerErrors = 500..<600
}

#if DEBUG
extension VectorTileClient {
    /// Test seam: whether a request for `url` is out, or its answer is kept.
    /// A lookup leaves one or the other behind as it starts, where a count of
    /// requests would race the request it starts, so this is what a test
    /// that proves an archive tile was not asked for reads.
    func isAskingOrHolding(_ url: URL) -> Bool {
        state.withLock { $0.inFlight[url] != nil || $0.kept[url] != nil }
    }
}
#endif
