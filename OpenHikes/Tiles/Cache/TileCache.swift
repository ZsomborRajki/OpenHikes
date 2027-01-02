//
//  TileCache.swift
//  OpenHikes
//
//  Three-tier (memory, ephemeral disk, durable disk) tile cache with async
//  network loading.
//

import Foundation
import MapKit
import Network
import os
import Synchronization
import UIKit

/// A renderer to tell once interactive fetching is allowed again. The call
/// always lands on the main queue; `Sendable` because ``TileCache`` holds these
/// across the network monitor's queue too.
protocol TileCacheObserver: AnyObject, Sendable {
    func tileCacheDidUnblockInteractiveFetches()
}

/// Caches map tiles in memory (`NSCache`) and on disk, fetching missing ones
/// over the network. Safe to call from any thread or task.
///
/// `@unchecked` for `memory` alone: `NSCache` is thread-safe but the SDK does
/// not declare it `Sendable`. Every other stored property is immutable or a
/// `Mutex`.
nonisolated final class TileCache: @unchecked Sendable {
    static let shared = TileCache(
        // No suite reaches the tile server, except the App Store frames, which
        // ask for it by name: *Tiles* in `AGENTS.md`.
        vectorArchives: VectorTileArchives.forThisLaunch(),
        // The downloaded countries, which their model opens into this.
        countryArchives: AppLaunchEnvironment.isRunningTests ? nil : .shared,
        relief: ReliefSquares.forThisLaunch()
    )

    static let logger = Logger(subsystem: "OpenHikes", category: "TileRequests")

    private static let maintenanceQueue = DispatchQueue(
        label: "com.openhikes.tile-cache-maintenance",
        qos: .utility
    )

    /// Runs synchronous cache maintenance serially away from the main thread.
    static func scheduleMaintenance(
        _ operation: @escaping @Sendable () -> Void
    ) {
        Task.detached(executorPreference: maintenanceQueue) {
            operation()
        }
    }

    /// Runs synchronous cache maintenance off-main and returns its result.
    static func performMaintenance<Value: Sendable>(
        _ operation: @escaping @Sendable () -> Value
    ) async -> Value {
        await Task.detached(executorPreference: maintenanceQueue) {
            operation()
        }.value
    }

    /// One tile in memory: the decoded image, and what the tier needs to decide
    /// whether it may still be served and what it costs. An `NSObject` only so
    /// that a test can subclass ``MemoryCache``.
    final class MemoryTile: NSObject, Sendable {
        let image: UIImage
        let storedAt: Date
        /// When this entry was admitted as stale: saved coverage past its age,
        /// or a tile drawn without all it needs, which is on no disk and counts
        /// from when what it was drawn from was read.
        ///
        /// It then answers reads for ``TileCache/staleCoverageRecheckInterval``
        /// instead of being turned away by the TTL. Kept out of this tier it
        /// could never appear, because `draw` paints only what the tier holds,
        /// and the load that reported it loaded would be missed and made again
        /// without end. The interval is what stops the stale tile from being
        /// the answer for good.
        let servedStaleAt: Date?
        /// What this entry costs the memory tier, measured once
        /// (``TileCache/decodedByteCost(of:)``).
        let byteCost: Int

        init(image: UIImage, storedAt: Date, servedStaleAt: Date? = nil) {
            self.image = image
            self.storedAt = storedAt
            self.servedStaleAt = servedStaleAt
            byteCost = TileCache.decodedByteCost(of: image)
            super.init()
        }
    }

    /// OSM requires cached tiles to honor response caching headers, or to use
    /// at least a seven-day TTL when the client does not persist those headers.
    ///
    /// A refresh deadline, not a deletion deadline: it deletes a browsing tile,
    /// and says only when to refresh a durable one
    /// (``storedModificationDate(for:in:referenceDate:)``).
    static let tileExpirationInterval: TimeInterval = 7 * 24 * 60 * 60

    /// The decoded bytes the memory tier holds on top of the tiles the map is
    /// drawing (``memoryBudget``), and all it holds before the map draws: 512
    /// raster tiles of 256 KB, or 128 of the 1 MB tiles drawn from vector
    /// tiles.
    ///
    /// It keeps the zoom either side of the one being read resident, and the
    /// wider tiles the renderer crops while the right ones load. A ceiling, not
    /// a reservation: `NSCache` still evicts under memory pressure.
    static let memoryByteLimit = 64 * 2 * 1024 * 1024

    /// The memory tier's ceiling, fitted to the tiles the map is drawing. See
    /// ``noteDrawn(_:at:)`` and `TileMemoryBudget.swift`.
    let memoryBudget = Mutex(TileMemoryBudget(headroom: TileCache.memoryByteLimit, ceiling: TileCache.memoryCeiling))

    typealias MemoryCache = NSCache<NSString, MemoryTile> // swiftlint:disable:this legacy_objc_type

    /// The memory tier, but for the tiles the map is drawing where this lets go
    /// of them (``drawnTiles``).
    let memory: MemoryCache

    /// See `DrawnTileHold.swift`.
    let drawnTiles = Mutex(DrawnTileHold(ceiling: TileCache.memoryCeiling))

    let directory: URL
    /// Tiles the hiker chose to keep, through ``AutoSaveTileStore``. Under
    /// Application Support, so unlike `directory` the OS never reclaims it.
    let durableDirectory: URL
    private let session: URLSession
    /// Draws the tiles of the providers drawn from vector tiles, or `nil` when
    /// none is. Shares ``session``. See `TileCache+VectorDrawing.swift`.
    let vectorTiles: VectorTileClient?
    /// Draws the same providers' tiles out of the downloaded countries, or
    /// `nil` with no vector source or no countries.
    let countryTiles: OfflineCountryDrawing?

    /// Live network conditions, updated by `NWPathMonitor`, which every load
    /// asks before it opens a connection.
    let conditions = Mutex(TileNetworkConditions())

    /// An entry whose ``MemoryTile/servedStaleAt`` is not after this moment no
    /// longer answers for the memory tier.
    ///
    /// Moved forward when interactive fetching is allowed again. Renderers
    /// answer that with a redraw, which reads the memory tier first, so an
    /// entry left standing would keep week-old ground on a map nobody pans.
    let staleCoverageInvalidatedAt = Mutex(Date.distantPast)

    var isOnline: Bool { conditions.withLock { $0.isOnline } }
    var networkConditions: TileNetworkConditions { conditions.withLock { $0 } }

    /// Reads the device's power state for the fetch policy. See `init`.
    let readPower: @Sendable () -> PowerState

    /// Network fetches in flight, by cache key: a tile two callers want costs
    /// the provider one request.
    private let inFlightFetches = Mutex([String: Task<FetchedTile?, Never>]())

    /// A load's right to file its tile. Each load has its own, so that one begun
    /// after a deletion does not renew the right of one from before it.
    struct MutationToken: Hashable {
        let key: String
        /// For a tile the map is to draw, the ``DrawnTileHold/round`` it is
        /// held in as it is filed.
        let mapRound: Int?
        let id = UUID()
    }

    /// The tokens of the loads under way. A load takes one before it looks for
    /// its tile, and files what it brought only while the token is in here. A
    /// deletion the hiker asks for takes out those of the tiles it deletes, so a
    /// response that lands after its tile was deleted cannot put it back.
    ///
    /// It takes them out and deletes under **one** acquisition. Under two, a
    /// load could file the tile between them. What a launch deletes on its own
    /// takes none out: a load that is fetching such a tile may keep the fresh
    /// copy.
    let mutationTokens = Mutex(Set<MutationToken>())

    /// For a load of `key`, which hands it back as it ends
    /// (``returnToken(_:)``).
    func takeToken(forKey key: String, isForMap: Bool = false) -> MutationToken {
        let token = MutationToken(key: key, mapRound: isForMap ? drawnTiles.withLock { $0.round } : nil)
        mutationTokens.withLock { _ = $0.insert(token) }
        return token
    }

    func returnToken(_ token: MutationToken) {
        mutationTokens.withLock { _ = $0.remove(token) }
    }

    /// Weakly held, so a deallocated renderer drops out without unregistering.
    struct WeakObserver: Sendable { weak var value: TileCacheObserver? }

    let observers = Mutex([WeakObserver]())

    let monitor = NWPathMonitor()
    private let monitorsNetwork: Bool

    /// Deadlines tile servers have asked for through `Retry-After`. See
    /// ``TileRetryAdvice``.
    let retryAdvice = Mutex(TileRetryAdvice())

    /// The two tiers' directory names, under whichever roots they end up in.
    private static let cacheDirectoryName = "OSMTiles"
    private static let durableDirectoryName = "OSMTilesSaved"

    /// - Parameters:
    ///   - storageRoot: parent of both tiers. `nil`, the app's, puts the
    ///     browsing tier under `Caches`, where the OS may reclaim it, and the
    ///     durable tier under `Application Support`, where it may not. A test
    ///     passes a temporary directory.
    ///   - sessionConfiguration: `nil` builds the standard one. A test passes
    ///     one with a `URLProtocol` stub, and the headers and connectivity
    ///     policy are applied to it either way.
    ///   - monitorsNetwork: `false` leaves reachability wherever
    ///     `setReachable(_:)` puts it.
    ///   - vectorArchives: what the providers drawn from vector tiles are drawn
    ///     from. `nil`, the default, fetches every tile from
    ///     ``TileProvider/rasterURL(forKey:)``.
    ///   - countryArchives: the downloaded countries those tiles are drawn from
    ///     before any server is asked. `nil` draws nothing from them.
    ///   - relief: where the heights are read for the providers that shade
    ///     their relief. `nil` draws them without it.
    ///   - memory: the memory tier's cache. A test hands in one of its own,
    ///     because an `NSCache` keeps nothing while the machine is short of
    ///     memory.
    ///   - readPower: whether the device is conserving. Injected because
    ///     ``PowerState/current`` is process-wide, and a suite that set it
    ///     would change every other suite's network decisions.
    init(
        storageRoot: URL? = nil,
        sessionConfiguration: URLSessionConfiguration? = nil,
        monitorsNetwork: Bool = true,
        vectorArchives: VectorTileArchives? = nil,
        countryArchives: OfflineCountryArchives? = nil,
        relief: ReliefSquares? = nil,
        memory: MemoryCache = MemoryCache(),
        readPower: @escaping @Sendable () -> PowerState = { .current }
    ) {
        self.readPower = readPower
        self.memory = memory
        let cacheRoot = storageRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let appSupportURLs = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )
        let durableRoot = storageRoot ?? appSupportURLs[0]
        directory = cacheRoot.appendingPathComponent(Self.cacheDirectoryName, isDirectory: true)
        durableDirectory = durableRoot.appendingPathComponent(Self.durableDirectoryName, isDirectory: true)
        Self.createDirectoryIfNeeded(at: directory)
        Self.createDirectoryIfNeeded(at: durableDirectory, excludeFromBackup: true)

        let config = Self.tileSessionConfiguration(from: sessionConfiguration)
        session = URLSession(configuration: config)
        (vectorTiles, countryTiles) = Self.vectorDrawing(vectorArchives, session, countryArchives, relief: relief)

        memory.totalCostLimit = Self.memoryByteLimit
        // A backstop for very small tiles. At any real size the byte limit
        // binds.
        memory.countLimit = 1024

        self.monitorsNetwork = monitorsNetwork
        if monitorsNetwork {
            startMonitoringNetwork()
        }
    }

    deinit {
        if monitorsNetwork { monitor.cancel() }
    }
}

/// One tile off the network: the bytes as served and the decoded image, on its
/// way to whichever tier the caller chooses.
struct FetchedTile: Sendable {
    let data: Data
    let image: UIImage
    /// Drawn without all it needs, so filed in neither tier. See
    /// ``VectorTileClient/Drawing``.
    var isProvisional = false
    /// When what it was drawn from was read, before the drawing began. A tile
    /// that was drawn while that changed is filed in neither tier either.
    let readAt: Date
}

nonisolated extension FetchedTile {
    /// The tile `drawn` from vector tiles, or `nil` where its bytes are no
    /// picture.
    init?(drawn: Data, readAt: Date, isProvisional: Bool = false) {
        guard let image = UIImage(data: drawn) else { return nil }
        self.init(data: drawn, image: image, isProvisional: isProvisional, readAt: readAt)
    }
}

nonisolated extension TileCache {

    /// Loads a tile for display and says what became of it: from memory, then
    /// disk (ephemeral, then durable), then the network, populating the faster
    /// tiers as it goes.
    ///
    /// ``loadTile(forKey:)`` keeps only the image. The overlay needs the
    /// rest, because only a request that failed earns a backoff, and one the
    /// policy never allowed does not.
    ///
    /// Saved coverage past ``tileExpirationInterval`` is refreshed if a request
    /// is allowed and lands, and answered as it is otherwise. Nothing here
    /// unlinks it to make room for a replacement:
    /// ``storeFetchedTile(_:forKey:in:token:)`` writes over it atomically or
    /// not at all.
    ///
    /// One answer a tile, so stale coverage waits for its refresh here, which
    /// suits a caller that draws once. The map makes its requests under
    /// ``TileLoadGate`` slots, where slow ones could hold that refresh for
    /// minutes, so it draws the saved copy first
    /// (``loadStoredTileResult(forKey:)``) and has it refreshed behind
    /// (``refreshStaleTileResult(forKey:)``).
    ///
    /// Asks ``TileNetworkPolicy`` as `.interactive`.
    ///
    /// - Parameter isForMap: Whether the map is to draw the tile, which is then
    ///   held for it (``DrawnTileHold``).
    @concurrent
    func loadTileResult(forKey key: String, isForMap: Bool = false) async -> TileLoadResult {
        assertOffMainThread(
            "loadTileResult(forKey:) stats and reads tile files synchronously — call it off the main thread"
        )
        let mutationToken = takeToken(forKey: key, isForMap: isForMap)
        defer { returnToken(mutationToken) }
        let stored = lookUpStoredTile(forKey: key, token: mutationToken)
        if let answer = stored.answer { return answer }
        return await requestTile(
            forKey: key,
            after: stored,
            answeringWithStaleCoverage: stored.hasStaleCoverage,
            token: mutationToken
        )
    }

    /// The half of ``loadTileResult(forKey:)`` that needs no tile server.
    /// Saved coverage past its age is published to the memory tier and answered
    /// as ``TileLoadResult/stale(_:)``, so the map draws it now and asks
    /// ``refreshStaleTileResult(forKey:)`` next. So is a downloaded
    /// country's tile whose relief still waits for heights. `nil` when only a
    /// request could answer.
    ///
    /// Never opens a connection, which is what lets the map ask it before it
    /// waits for a ``TileLoadGate`` slot.
    @concurrent
    func loadStoredTileResult(forKey key: String) async -> TileLoadResult? {
        assertOffMainThread(
            "loadStoredTileResult(forKey:) stats and reads tile files synchronously — call it off the main thread"
        )
        let mutationToken = takeToken(forKey: key, isForMap: true)
        defer { returnToken(mutationToken) }
        let stored = lookUpStoredTile(forKey: key, token: mutationToken)
        if let answer = stored.answer { return answer }
        guard stored.hasStaleCoverage else {
            return countryTileAheadOfItsHeights(forKey: key, token: mutationToken)
        }
        return staleCoverage(forKey: key, reason: "refresh-pending", token: mutationToken)
            .map(TileLoadResult.stale)
    }

    /// The refresh ``loadStoredTileResult(forKey:)`` leaves to the map.
    ///
    /// Skips the memory tier, where the stale copy would answer, and asks the
    /// disk again, because another load may have refreshed the tile while this
    /// one waited for its slot. Answers with what the request came to, never
    /// with the saved copy, which is drawn already: the renderer backs off on
    /// the outcome.
    @concurrent
    func refreshStaleTileResult(forKey key: String) async -> TileLoadResult {
        assertOffMainThread(
            "refreshStaleTileResult(forKey:) writes tile files synchronously — call it off the main thread"
        )
        let mutationToken = takeToken(forKey: key, isForMap: true)
        defer { returnToken(mutationToken) }
        let stored = lookUpDiskTile(forKey: key, token: mutationToken)
        if let answer = stored.answer { return answer }
        return await requestTile(
            forKey: key,
            after: stored,
            answeringWithStaleCoverage: false,
            token: mutationToken
        )
    }

    /// The half of a load that needs a tile server: the network policy, any
    /// `Retry-After` standing for the tile, then one request, written back to
    /// the tier `stored` found the key in.
    ///
    /// `answeringWithStaleCoverage` has a request that brings nothing answered
    /// with the saved copy. The map's refresh passes `false`: its copy is drawn
    /// already, so the outcome is the only news.
    private func requestTile(
        forKey key: String,
        after stored: StoredTileLookup,
        answeringWithStaleCoverage: Bool,
        token: MutationToken
    ) async -> TileLoadResult {
        // Asked once for both halves of the load. A country's tile short of its
        // heights waits for them only if a request may follow; asked twice, the
        // network could allow the wait and refuse the request, and the tile
        // would be answered with nothing.
        let decision = networkDecision(for: .interactive)
        // A downloaded country holds the tile: drawn with no connection.
        let held = countryTile(forKey: key, wasDurable: stored.wasDurable, token: token, mayFetch: decision.isAllowed)
        if let held { return held }
        // The reason goes down with the refusal, or a tile that never loads
        // says nothing about why.
        guard decision.isAllowed else {
            #if DEBUG
            Self.logger.debug(
                "Skipped tile \(key, privacy: .public): \(decision.reason ?? "", privacy: .public)"
            )
            #endif
            return withheldFetch(
                forKey: key,
                reason: decision.reason ?? "unknown",
                hasStaleCoverage: answeringWithStaleCoverage,
                token: token,
                otherwise: .suppressed
            )
        }

        // Held back here because the renderer cannot do it for saved coverage:
        // that is answered `.loaded`, which clears the renderer's failure log,
        // and the tile would be asked for again when its memory entry lapses,
        // inside the `Retry-After`. With nothing saved this is `.failed`, and
        // the renderer reads the same deadline as its floor. A provider drawn
        // from vector tiles asks another server first, so its deadline is
        // honored in `fetchTile`, on the way to the raster server.
        if retryDeadline(forKey: key) != nil {
            return withheldFetch(
                forKey: key,
                reason: "retry-after",
                hasStaleCoverage: answeringWithStaleCoverage,
                token: token,
                otherwise: .failed
            )
        }

        guard let fetched = await fetchTileOnce(forKey: key) else {
            // Allowed, and still didn't land: a timeout, a 500, a captive
            // portal.
            if answeringWithStaleCoverage,
               let stale = staleCoverage(forKey: key, reason: "refresh-failed", token: token) {
                return .loaded(stale)
            }
            return .failed
        }
        return keepFetchedTile(fetched, forKey: key, wasDurable: stored.wasDurable, token: token)
    }

    /// Files `fetched` and answers with it, or with `.failed` where the key was
    /// deleted meanwhile.
    func keepFetchedTile(
        _ fetched: FetchedTile,
        forKey key: String,
        wasDurable: Bool,
        token: MutationToken
    ) -> TileLoadResult {
        // Written to neither tier, so the tile is drawn again once its memory
        // entry lapses rather than filed for a week as it is. A saved copy
        // stays on disk.
        if fetched.isProvisional || isRedrawn(key, storedAt: fetched.readAt) {
            return publishStaleCoverage(fetched.image, forKey: key, token: token, readAt: fetched.readAt)
                ? .loaded(fetched.image)
                : .failed
        }
        // Back into the tier it came from. A refreshed durable tile filed in
        // the browsing tier would leave a hike claiming bytes the OS may
        // reclaim.
        return storeFetchedTile(fetched, forKey: key, in: wasDurable ? .durable : .browsing, token: token)
            ? .loaded(fetched.image)
            : .failed
    }

    /// One request per key, however many callers ask at once: the first starts
    /// it and the rest await it. Where the bytes are filed is each caller's
    /// business.
    ///
    /// The task clears its own entry, so a finished one is never handed out and
    /// a later caller never starts a second beside a running one.
    private func fetchTileOnce(forKey key: String) async -> FetchedTile? {
        let fetch = inFlightFetches.withLock { tasks -> Task<FetchedTile?, Never> in
            if let existing = tasks[key] { return existing }
            let task = Task { [weak self] () -> FetchedTile? in
                guard let self else { return nil }
                // A downloaded country may hold the tile and wait only for its
                // heights.
                var fetched = await countryTileWithFetchedHeights(forKey: key)
                if fetched == nil { fetched = await fetchTile(forKey: key) }
                inFlightFetches.withLock { $0[key] = nil }
                return fetched
            }
            tasks[key] = task
            return task
        }
        return await fetch.value
    }

    /// Files freshly fetched bytes in `tier` and publishes them to memory,
    /// unless the key was deleted while the fetch was in flight.
    ///
    /// `.atomic`, so an app killed mid-write still has a whole tile.
    func storeFetchedTile(
        _ fetched: FetchedTile,
        forKey key: String,
        in tier: StorageTier,
        token: MutationToken
    ) -> Bool {
        let paths = filePaths(forKey: key)
        let destination = tier == .durable ? paths.durable : paths.cached
        return mutationTokens.withLock { tokens in
            guard tokens.contains(token) else { return false }
            do {
                try fetched.data.write(to: destination, options: .atomic)
            } catch {
                logFileError(error, operation: "write cached tile", url: destination)
            }
            // Auto-save may have made the tile durable meanwhile.
            discardRedundantCachedCopy(forKey: key)
            cacheInMemory(fetched.image, storedAt: Date(), forKey: key, mapRound: token.mapRound)
            return true
        }
    }

    private static let httpSuccessRange = 100 * 2..<100 * 3

    /// One tile off the network, validated and decoded, with nothing written.
    /// Go through ``fetchTileOnce(forKey:)``.
    private func fetchTile(forKey key: String) async -> FetchedTile? {
        // A provider drawn from vector tiles asks the tile server first, and
        // comes down to the raster server below when that brings nothing. Not
        // when the device is offline, nor when the server is failing over a
        // saved copy, which stays the tile rather than be replaced for a week
        // by a raster one.
        let vector = await vectorTiles?.datedDrawing(forKey: key)
        let readAt = vector?.readAt ?? Date()
        switch vector?.drawing {
        case let .png(drawn):
            if let tile = FetchedTile(drawn: drawn, readAt: readAt) { return tile }
        case let .provisional(drawn):
            if let tile = FetchedTile(drawn: drawn, readAt: readAt, isProvisional: true) { return tile }
        case .unavailable where durableImage(forKey: key) != nil, .offline:
            return nil
        case .fallBack, .unavailable, nil:
            break
        }
        // With no raster tile in the map's own colors the load fails, and is
        // tried again.
        guard let url = TileProvider.rasterURL(forKey: key) else { return nil }
        // A deadline stands for its URL, whichever style asks: the comparison
        // style asks the very URL the vector style falls back to.
        if retryDeadline(for: url) != nil {
            #if DEBUG
            Self.logger.debug("Withheld tile \(key, privacy: .public): retry-after")
            #endif
            return nil
        }
        #if DEBUG
        Self.logger.debug("Requesting tile \(key, privacy: .public) from \(url, privacy: .public)")
        #endif
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse else {
                #if DEBUG
                Self.logger.error("Tile \(key, privacy: .public): response was not HTTP")
                #endif
                return nil
            }
            guard Self.httpSuccessRange.contains(http.statusCode) else {
                // Filed for the renderer's backoff. Nothing in this file waits
                // on it.
                recordRetryAdvice(from: http, for: url)
                #if DEBUG
                let tileErrMsg = "Tile \(key) failed: HTTP \(http.statusCode)"
                    + " (\(data.count)b) from \(url)"
                Self.logger.error("\(tileErrMsg, privacy: .public)")
                #endif
                return nil
            }
            guard let image = UIImage(data: data) else {
                #if DEBUG
                let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? "unknown"
                let tileDecodeErr = "Tile \(key) failed: undecodable"
                    + " (\(data.count)b HTTP \(http.statusCode) \(contentType))"
                Self.logger.error("\(tileDecodeErr, privacy: .public)")
                #endif
                return nil
            }

            #if DEBUG
            Self.logger.debug("Fetched tile \(key, privacy: .public) (\(data.count, privacy: .public) bytes)")
            #endif
            return FetchedTile(data: data, image: image, readAt: readAt)
        } catch {
            #if DEBUG
            let reqErr = error.localizedDescription
            Self.logger.error("Tile \(key, privacy: .public) request failed: \(reqErr, privacy: .public)")
            #endif
            return nil
        }
    }

    /// Moves the browsing copy of a tile into durable storage, bytes unchanged.
    /// Used by ``AutoSaveTileStore`` for tiles already drawn.
    ///
    /// Returns whether the tile is durably stored, including when it already
    /// was, which is what lets a second hike over the same ground claim the
    /// first one's tiles.
    ///
    /// - Parameter racingWriter: **test seam**. Runs between the two tier
    ///   checks below, where another writer promoting the same key can move the
    ///   cached copy away.
    @discardableResult func promoteCachedTile(
        forKey key: String,
        racingWriter: () -> Void = { /* no-op */ }
    ) -> Bool {
        assertOffMainThread(
            "promoteCachedTile(forKey:) stats and moves tile files synchronously — call it off the main thread"
        )
        let paths = filePaths(forKey: key)
        if storedModificationDate(for: paths.durable, in: .durable) != nil {
            return mutationTokens.withLock { _ in
                // What is left is which copy the durable tier should hold.
                if !adoptNewerCachedCopy(cached: paths.cached, durable: paths.durable) {
                    discardRedundantCachedCopy(forKey: key)
                }
                return true
            }
        }
        racingWriter()
        guard storedModificationDate(for: paths.cached, in: .browsing) != nil else {
            // No cached copy is not "not saved": a racer promoting the same key
            // may have moved it since the durable check above. The move is a
            // rename, so it has landed by now, and `false` would give back a
            // claim whose bytes are on disk.
            return storedModificationDate(for: paths.durable, in: .durable) != nil
        }

        return mutationTokens.withLock { _ in
            // Re-checked under the lock, because two writers racing one key can
            // both pass the check above, and the clear below would delete the
            // tile the other one wrote.
            if storedModificationDate(for: paths.durable, in: .durable) != nil {
                discardRedundantCachedCopy(forKey: key)
                return true
            }
            do {
                // `moveItem` refuses to overwrite.
                _ = removeItemIgnoringNotFound(
                    at: paths.durable,
                    operation: "replace durable tile"
                )
                try FileManager.default.moveItem(at: paths.cached, to: paths.durable)
                return true
            } catch {
                // Another writer may have produced the durable copy, which is a
                // save too.
                if storedModificationDate(for: paths.durable, in: .durable) != nil {
                    discardRedundantCachedCopy(forKey: key)
                    return true
                }
                #if DEBUG
                Self.logger.debug(
                    // swiftlint:disable:next line_length
                    "No cached tile to save for \(key, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                #endif
                return false
            }
        }
    }

    /// Removes expired tiles from the browsing tier, and any browsing copy of a
    /// tile stored durably too. Runs at launch.
    ///
    /// Durable tiles are not swept by age
    /// (``storedModificationDate(for:in:referenceDate:)``). What bounds them
    /// goes by what a hike claims.
    ///
    /// Disk only. Dropping the memory tier here would throw away the tiles on
    /// screen while the app is launching, and
    /// ``memoryImage(forKey:referenceDate:)`` applies the same TTL on read.
    @discardableResult func removeExpiredTiles(referenceDate: Date = Date()) -> Int {
        assertOffMainThread(
            "removeExpiredTiles() enumerates and deletes tile files synchronously — call it off the main thread"
        )

        func isStale(_ file: URL) -> Bool {
            // ``modificationDate(of:)`` clears the date the enumeration cached
            // on the URL, which was read before the lock below was taken. An
            // unreadable date counts as stale here.
            modificationDate(of: file)
                .map { isExpired($0, referenceDate: referenceDate) } ?? true
        }

        func remove(_ file: URL) -> Bool {
            removeItemIgnoringNotFound(
                at: file,
                operation: "remove expired tile"
            )
        }

        var removed = 0

        // Durable first, so a browsing copy of one is known for a duplicate.
        // Only names are read, so it needs no lock.
        let durableNames = Set(allTileFiles(in: durableDirectory).map(\.lastPathComponent))

        for file in allTileFiles(in: directory) {
            mutationTokens.withLock { _ in
                let name = file.lastPathComponent
                let isDuplicate = durableNames.contains(name)
                guard isStale(file) || isDuplicate else { return }
                // A duplicate whose browsing copy is the newer is promoted, not
                // dropped.
                if isDuplicate,
                   adoptNewerCachedCopy(
                       cached: file,
                       durable: durableDirectory.appendingPathComponent(name)
                   ) {
                    removed += 1
                    return
                }
                if remove(file) { removed += 1 }
            }
        }

        return removed
    }

    func diskName(for key: String) -> String {
        key.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "@", with: "_")
    }

    /// Where a key's tile may sit, in each tier.
    ///
    /// **At most one of these exists at a time**, or the same bytes cost the
    /// storage twice. Every write path leaves exactly one behind, and the
    /// measuring paths count a key once regardless.
    func filePaths(forKey key: String) -> (cached: URL, durable: URL) {
        let name = diskName(for: key)
        return (
            cached: directory.appendingPathComponent(name),
            durable: durableDirectory.appendingPathComponent(name)
        )
    }
}
