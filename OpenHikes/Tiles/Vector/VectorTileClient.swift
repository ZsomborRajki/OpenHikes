//
//  VectorTileClient.swift
//  OpenHikes
//
//  Turns a cache key into a drawn tile, for the providers drawn from vector
//  tiles, as PNG bytes the cache files like any tile.
//
//  What a tile comes to when it is not simply drawn (``Drawing``):
//  - The server is failing: the saved copy stays the tile, or the raster tile
//    stands in (``Drawing/unavailable``).
//  - The archive has nothing there, or its bytes cannot be read: the raster
//    tile (``Drawing/fallBack``).
//  - The device has no connection: nothing, or a raster tile would be filed for
//    a week among the drawn ones (``Drawing/offline``).
//  - The archive is gone (410): the manifest is read again
//    (``VectorTileArchives``) and the tile drawn from what it names now.
//  - The extras or the heights are missing: drawn without them and never filed
//    (``Drawing/provisional(_:)``). They are never a reason to fall back.
//
//  A tile deeper than the archive is drawn from the archive tile containing it,
//  so sixteen tiles of zoom 17 share one of zoom 15.
//

import Foundation
import OrderedCollections
import os
import Synchronization

nonisolated final class VectorTileClient: Sendable {
    static let logger = Logger(subsystem: "OpenHikes", category: "VectorTiles")

    /// How long an archive is passed over after it fails, at the least, so a
    /// screenful of tiles does not wait on it. That archive alone: extras that
    /// fail leave the basemap asked.
    static let failurePause: Duration = .seconds(60)
    /// How long one request may take before it counts as the server failing:
    /// well under the session's own minute, because every tile that waits here
    /// is not yet drawn from the fallback.
    static let requestTimeout: TimeInterval = 10
    /// Archive tiles kept in memory, as served, and the answers that there is
    /// none. A zoom-15 tile is tens of kilobytes, so a few megabytes at most.
    static let keptArchiveTiles = 128

    let archives: VectorTileArchives
    /// Where the heights of a tile's ground are read, or `nil` for a client
    /// that draws no relief.
    private let relief: ReliefSquares?
    private let session: URLSession
    private let now: @Sendable () -> ContinuousClock.Instant
    private let state = Mutex(State())

    private struct State {
        /// Until when each archive is passed over, by its address.
        var pausedUntil: [URL: ContinuousClock.Instant] = [:]
        /// By the archive tile's address: its bytes, or the answer that there
        /// is none (``Fetch/missing``). The one kept longest is first, and the
        /// first to go.
        var kept: OrderedDictionary<URL, Fetch> = [:]
        var inFlight: [URL: Task<Fetch, Never>] = [:]
    }

    /// What the tile server made of one tile. Where the raster tile stands in,
    /// it does so for a map in Carto's colors alone
    /// (``TileProvider/rasterURL(forKey:)``); another map's tile fails and is
    /// tried again.
    enum Drawing: Sendable, Equatable {
        /// The tile, drawn, as PNG bytes.
        case png(Data)
        /// Drawn without the extras or the heights that could not be had:
        /// shown, never filed, and drawn again once they can be asked for, or
        /// an outage of a minute would leave a week of tiles without their
        /// gates and car parks.
        case provisional(Data)
        /// The raster server's tile is drawn instead.
        case fallBack
        /// The server is failing, or its archive is passed over after a
        /// failure. A saved copy stays the tile, or a raster tile in another
        /// look and with the local names would take its place for a week. Where
        /// there is none, the raster tile stands in.
        case unavailable
        /// The device reached no server: the load fails, and is tried again.
        case offline
    }

    /// What one request for an archive tile came to.
    enum Fetch: Sendable, Equatable {
        case tile(Data)
        /// The archive has nothing there. Kept as a tile is.
        case missing
        /// The server refused this one tile, and is still asked for the next.
        case refused
        /// The server has no such archive any more: the manifest is read again.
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

        /// Whether this can still come to a tile.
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
    ///   - session: the cache's own, so the tile server is told who is asking.
    ///   - now: the clock ``failurePause`` is measured on, injected for tests.
    init(
        archives: VectorTileArchives,
        session: URLSession,
        relief: ReliefSquares? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.archives = archives
        self.relief = relief
        self.session = session
        self.now = now
    }

    /// Whether `key` names a tile of a provider this client draws.
    func draws(_ key: String) -> Bool {
        TileCacheKey.named(key).map { archives.source(for: $0.providerID) != nil } ?? false
    }

    /// What ``datedDrawing(forKey:)`` gives, or `nil` where the server answered
    /// that an archive is gone and the manifest names another now.
    private func drawing(forKey key: String) async -> Drawing? {
        guard let named = TileCacheKey.named(key),
              let source = archives.source(for: named.providerID)
        else { return .fallBack }
        let reader = archives.reader
        let target = VectorTileAddress(z: named.z, x: named.x, y: named.y)
        let dataTile = source.dataTile(for: target)
        // Both asked for before either is waited on, unless the basemap already
        // says it will not come to a tile.
        let basemapURL = source.url(of: dataTile)
        let basemap = lookUp(basemapURL, in: source.archiveURL)
        var extras: (url: URL, lookup: Lookup)?
        if basemap.mayBeATile, let archive = source.extras?.archiveURL, let url = source.extrasURL(of: dataTile) {
            extras = (url, lookUp(url, in: archive))
        }
        switch await Self.result(of: basemap) {
        case let .tile(bytes):
            // Read before the extras are waited on: an unreadable basemap falls
            // back at once, however long they take.
            let served = Served(url: basemapURL, bytes: bytes)
            guard let tile = VectorTileRasterizer.archiveTile(
                served.archiveBytes, of: .basemap, language: reader.language
            ) else {
                forget(served)
                return .fallBack
            }
            // Asked for only now that there is a basemap to draw them into:
            // nothing stops a square once it is asked for, and each is a
            // hundred kilobytes.
            let heights = heights(under: target, providerID: named.providerID)
            let added = await extrasTile(extras)
            if added.isRetired, await archives.moved(from: source, for: named.providerID) { return nil }
            return await draw(
                (tile, served),
                extras: added,
                heights: heights?.value,
                from: dataTile,
                as: Target(tile: target, key: key, providerID: named.providerID, reader: reader)
            )
        case .offline:
            return .offline
        case .retired:
            return await drawingAfterRetirement(of: source, providerID: named.providerID)
        case .unavailable, nil:
            #if DEBUG
            Self.logger.debug("Vector tile \(key, privacy: .public): archive failing, or passed over after a failure")
            #endif
            return .unavailable
        case .missing, .refused:
            return .fallBack
        }
    }

    /// A tile after the server answered that `source`'s basemap is gone: `nil`,
    /// to be drawn again from the archive the manifest names now, once, because
    /// a move away from that one waits out a read just made. Where the manifest
    /// could not be read, the server is failing.
    private func drawingAfterRetirement(of source: VectorTileSource, providerID: String) async -> Drawing? {
        if await archives.moved(from: source, for: providerID) { return nil }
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

    /// The extras' tile as served, and whether the drawing has all it will get:
    /// not after a failure, which the next request may put right. A tile they
    /// have nothing at, or one too wide for them, is complete.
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

    /// The read of the heights under `target`, begun, or `nil` where the tile
    /// is given no relief.
    private func heights(
        under target: VectorTileAddress,
        providerID: String
    ) -> Task<ReliefSquares.Answer, Never>? {
        guard let relief, TileProvider.relief(forProviderID: providerID) != nil, ReliefSquares.shades(target)
        else { return nil }
        return Task { await relief.heights(under: target) }
    }

    /// What a drawing is of: the tile, its cache key and its provider.
    private struct Target {
        let tile: VectorTileAddress
        let key: String
        let providerID: String
        let reader: VectorTileRasterizer.Reader
    }

    /// The basemap's tile with the extras' merged into it, drawn as `target`.
    /// Unreadable extras are forgotten, and leave the drawing provisional, as
    /// heights that could not all be had do: it has the relief of the squares
    /// that could.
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
            reader: target.reader,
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

    /// One tile of `archive`: kept, already being fetched, or fetched now
    /// unless the archive is being passed over.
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
                // Two requests can fail together, and the last back must not
                // cut short the longer wait the first was told.
                state.pausedUntil[archive] = max(state.pausedUntil[archive] ?? instant, instant + pause)
            case .refused, .retired, .offline:
                break
            }
        }
    }

    /// Drops bytes that could not be read, such as an HTML page served as a
    /// tile, so the next tile that needs them asks the server again. Bytes
    /// fetched again since are left alone.
    private func forget(_ served: Served) {
        state.withLock { state in
            guard state.kept[served.url] == .tile(served.bytes) else { return }
            state.kept[served.url] = nil
        }
    }

    /// The archive tile at `url`. A connection lost mid-request can be the
    /// server's doing or the phone's, so it is asked again once, as Apple
    /// advises for a request that can be repeated (QA1941); a second loss is
    /// the server's.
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

    private static func failure(_ error: any Error, for url: URL) -> Fetch {
        #if DEBUG
        let reason = error.localizedDescription
        logger.error("Vector tile \(url, privacy: .public) failed: \(reason, privacy: .public)")
        #endif
        return outcome(of: error)
    }

    /// A request that failed before any response, read as the server's failure
    /// or the device's.
    static func outcome(of error: any Error) -> Fetch {
        guard let failure = error as? URLError, deviceFailures.contains(failure.code) else {
            return .unavailable(pause: failurePause)
        }
        return .offline
    }

    /// The failures of the device's own connection. A timeout is not among
    /// them, because a server that hangs times out too, nor is a connection
    /// lost mid-request, because a server can drop one.
    private static let deviceFailures: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    ]

    /// A response read as the server's health and the tile's. A failing server
    /// is passed over for ``failurePause``, or the longer `retryAfter` it asked
    /// for.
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
    /// How the OpenHikes tile server says an archive has nothing at a tile: a
    /// 204 inside the archive's zooms, a 404 outside them. An empty 200 is read
    /// so too.
    private static let httpNothingThere: Set<Int> = [httpOK, httpNoContent, httpNotFound]
    private static let httpNoContent = 204
    private static let httpNotFound = 404
    /// How the OpenHikes tile server says it has no archive of that name.
    private static let httpGone = 410
    private static let httpTooManyRequests = 429
    private static let httpServerErrors = 500..<600
}

nonisolated extension VectorTileClient {
    /// The tile `key` names, drawn, or what to do instead, and when what it is
    /// drawn by was read: later than the load began where the archive it began
    /// with is gone. Reading and drawing one is tens of milliseconds of work.
    @concurrent
    func datedDrawing(forKey key: String) async -> (drawing: Drawing, readAt: Date) {
        while true {
            let readAt = Date()
            if let drawing = await drawing(forKey: key) { return (drawing, readAt) }
        }
    }
}

#if DEBUG
extension VectorTileClient {
    /// Test seam: whether a request for `url` is out, or its answer is kept. A
    /// lookup leaves one or the other as it starts, where a count of requests
    /// would race it.
    func isAskingOrHolding(_ url: URL) -> Bool {
        state.withLock { $0.inFlight[url] != nil || $0.kept[url] != nil }
    }
}
#endif
