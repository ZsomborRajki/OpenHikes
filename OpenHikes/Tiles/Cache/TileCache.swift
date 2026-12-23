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

#if canImport(UIKit)
import UIKit
typealias TileImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias TileImage = NSImage
#endif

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
    /// whether it may still be served and what it costs.
    final class MemoryTile {
        let image: TileImage
        let storedAt: Date
        /// When this entry was admitted as stale: saved coverage past its age,
        /// or a tile drawn without all it needs, which is on no disk.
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

        init(image: TileImage, storedAt: Date, servedStaleAt: Date? = nil) {
            self.image = image
            self.storedAt = storedAt
            self.servedStaleAt = servedStaleAt
            byteCost = TileCache.decodedByteCost(of: image)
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

    // swiftlint:disable:next legacy_objc_type
    let memory = NSCache<NSString, MemoryTile>()
    let directory: URL
    /// Tiles the hiker chose to keep, by a download or through
    /// ``AutoSaveTileStore``. Under Application Support, so unlike `directory`
    /// the OS never reclaims it.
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

    /// Stale saved coverage admitted to the memory tier before this moment no
    /// longer answers for it.
    ///
    /// Moved forward when interactive fetching is allowed again. Renderers
    /// answer that with a redraw, which reads the memory tier first, so an
    /// entry left standing would keep week-old ground on a map nobody pans.
    let staleCoverageInvalidatedAt = Mutex(Date.distantPast)

    var isOnline: Bool { conditions.withLock { $0.isOnline } }
    var networkConditions: TileNetworkConditions { conditions.withLock { $0 } }

    /// Reads the device's power state for the fetch policy. See `init`.
    let readPower: @Sendable () -> PowerState

    /// Network fetches in flight, by cache key. The map and a download ask
    /// through different entry points, and a tile both want costs the provider
    /// one request.
    private let inFlightFetches = Mutex([String: Task<FetchedTile?, Never>]())

    struct MutationToken: Equatable {
        let global: UInt64
        let name: UInt64
    }

    /// Orders disk and memory writes against deletion: a fetch takes a token
    /// before it awaits the network, and deleting that tile invalidates it.
    /// Keyed by disk name (``MutationVersions/names``).
    let mutationVersions: Mutex<MutationVersions>

    /// Deletes a tile and invalidates its token under **one** acquisition of
    /// ``TileCache/mutationVersions``. Under two, a fetch holding the old token
    /// could write the tile back between them.
    ///
    /// It bumps this tile's own row and never the epoch: a trim or a reclaim
    /// runs while the map is browsed, and an epoch bump per tile would discard
    /// every unrelated response in flight.
    ///
    /// - Returns: Whether the file was removed, and so whether its size counts
    ///   as freed. `false` for one already gone.
    func removeTileInvalidatingToken(at url: URL, operation: String) -> Bool {
        mutationVersions.withLock { versions -> Bool in
            guard removeItemIgnoringNotFound(at: url, operation: operation) else {
                return false
            }
            versions.invalidate(url.lastPathComponent)
            return true
        }
    }

    /// Weakly held, so a deallocated renderer drops out without unregistering.
    struct WeakObserver: Sendable { weak var value: TileCacheObserver? }

    let observers = Mutex([WeakObserver]())

    let monitor = NWPathMonitor()
    private let monitorsNetwork: Bool

    /// Durable bytes held per ``DurableTileQuota/id``, for the providers whose
    /// terms cap them. Measured by one directory walk and kept up after; see
    /// `TileCache+DurableQuota.swift`.
    ///
    /// Its own lock, because that walk must not happen under
    /// `mutationVersions`. Where both are taken, `mutationVersions` is the
    /// outer one.
    let durableQuotaBytes = Mutex<[String: Int64]>([:])
    /// See `durableByteLimitScale` on ``init``.
    let durableByteLimitScale: Double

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
    ///   - mutationKeyLimit: how many per-tile deletion versions are held
    ///     before the table is compacted.
    ///   - vectorArchives: what the providers drawn from vector tiles are drawn
    ///     from. `nil`, the default, fetches every tile from its raster
    ///     template.
    ///   - countryArchives: the downloaded countries those tiles are drawn from
    ///     before any server is asked. `nil` draws nothing from them.
    ///   - relief: where the heights are read for the providers that shade
    ///     their relief. `nil` draws them without it.
    ///   - durableByteLimitScale: shrinks every provider's durable ceiling by
    ///     this factor, so a test reaches one with a handful of tiles. Scaled
    ///     rather than replaced, so a provider with no ceiling still has none.
    ///   - readPower: whether the device is conserving. Injected because
    ///     ``PowerState/current`` is process-wide, and a suite that set it
    ///     would change every other suite's network decisions.
    init(
        storageRoot: URL? = nil,
        sessionConfiguration: URLSessionConfiguration? = nil,
        monitorsNetwork: Bool = true,
        mutationKeyLimit: Int = TileCache.mutationKeyVersionLimit,
        vectorArchives: VectorTileArchives? = nil,
        countryArchives: OfflineCountryArchives? = nil,
        relief: ReliefSquares? = nil,
        durableByteLimitScale: Double = 1,
        readPower: @escaping @Sendable () -> PowerState = { .current }
    ) {
        self.readPower = readPower
        self.durableByteLimitScale = durableByteLimitScale
        mutationVersions = Mutex(MutationVersions(keyLimit: mutationKeyLimit))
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
/// way to whichever tier the caller chooses. At file scope so the conditional
/// conformance below can name it.
struct FetchedTile {
    let data: Data
    let image: TileImage
    /// Drawn without all it needs, so filed in neither tier. See
    /// ``VectorTileClient/Drawing``.
    var isProvisional = false
}

#if canImport(UIKit)
// Checked, because `UIImage` is declared `NS_SWIFT_SENDABLE`.
extension TileCache.MemoryTile: Sendable {}
extension FetchedTile: Sendable {}
#elseif canImport(AppKit)
// `NSImage` is not, so unchecked: a tile is decoded before it is boxed and
// never written to again. Nothing builds this today.
extension TileCache.MemoryTile: @unchecked Sendable {}
extension FetchedTile: @unchecked Sendable {}
#endif

nonisolated extension TileCache {

    /// Loads a tile for display and says what became of it: from memory, then
    /// disk (ephemeral, then durable), then the network, populating the faster
    /// tiers as it goes.
    ///
    /// ``loadTile(forKey:url:)`` keeps only the image. The overlay needs the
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
    /// (``refreshStaleTileResult(forKey:url:)``).
    ///
    /// `@concurrent`, because everything below the memory hit is synchronous
    /// disk work, which would otherwise run on a main-actor caller's executor.
    ///
    /// Asks ``TileNetworkPolicy`` as `.interactive`. Work ahead of need goes
    /// through ``saveTileDurably(forKey:url:)``.
    @concurrent
    func loadTileResult(forKey key: String, url: URL) async -> TileLoadResult {
        assertOffMainThread(
            "loadTileResult(forKey:url:) stats and reads tile files synchronously — call it off the main thread"
        )
        let mutationToken = mutationToken(forKey: key)
        let stored = lookUpStoredTile(forKey: key, token: mutationToken)
        if let answer = stored.answer { return answer }
        return await requestTile(
            forKey: key,
            url: url,
            after: stored,
            answeringWithStaleCoverage: stored.hasStaleCoverage,
            token: mutationToken
        )
    }

    /// The half of ``loadTileResult(forKey:url:)`` that needs no tile server.
    /// Saved coverage past its age is published to the memory tier and answered
    /// as ``TileLoadResult/stale(_:)``, so the map draws it now and asks
    /// ``refreshStaleTileResult(forKey:url:)`` next. So is a downloaded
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
        let mutationToken = mutationToken(forKey: key)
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
    func refreshStaleTileResult(forKey key: String, url: URL) async -> TileLoadResult {
        assertOffMainThread(
            "refreshStaleTileResult(forKey:url:) writes tile files synchronously — call it off the main thread"
        )
        let mutationToken = mutationToken(forKey: key)
        let stored = lookUpDiskTile(forKey: key, token: mutationToken)
        if let answer = stored.answer { return answer }
        return await requestTile(
            forKey: key,
            url: url,
            after: stored,
            answeringWithStaleCoverage: false,
            token: mutationToken
        )
    }

    /// The half of a load that needs a tile server: the network policy, any
    /// `Retry-After` standing for the URL, then one request, written back to
    /// the tier `stored` found the key in.
    ///
    /// `answeringWithStaleCoverage` has a request that brings nothing answered
    /// with the saved copy. The map's refresh passes `false`: its copy is drawn
    /// already, so the outcome is the only news.
    private func requestTile(
        forKey key: String,
        url: URL,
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
        // honored in `fetchTile`, on the way to the template.
        if !isDrawnFromVectorTiles(key), retryDeadline(for: url) != nil {
            return withheldFetch(
                forKey: key,
                reason: "retry-after",
                hasStaleCoverage: answeringWithStaleCoverage,
                token: token,
                otherwise: .failed
            )
        }

        guard let fetched = await fetchTileOnce(forKey: key, url: url) else {
            // Allowed, and still didn't land: a timeout, a 500, a captive
            // portal.
            if answeringWithStaleCoverage,
               let stale = staleCoverage(forKey: key, reason: "refresh-failed", token: token) {
                return .loaded(stale)
            }
            return .failed
        }
        // Written to neither tier, so the tile is drawn again once its memory
        // entry lapses rather than filed for a week as it is. A saved copy
        // stays on disk.
        if fetched.isProvisional {
            return publishStaleCoverage(fetched.image, forKey: key, token: token) ? .loaded(fetched.image) : .failed
        }
        // Back into the tier it came from. A refreshed durable tile filed in
        // the browsing tier would leave a hike claiming bytes the OS may
        // reclaim.
        guard storeFetchedTile(
            fetched,
            forKey: key,
            in: stored.wasDurable ? .durable : .browsing,
            token: token
        ) else { return .failed }
        return .loaded(fetched.image)
    }

    /// Fetches a tile straight into durable storage, for a download: `Caches`
    /// is the first thing purged under storage pressure. Returns whether the
    /// tile is durably saved.
    ///
    /// `@concurrent`, because the move and the write are synchronous.
    @concurrent
    @discardableResult func saveTileDurably(forKey key: String, url: URL) async -> Bool {
        assertOffMainThread(
            "saveTileDurably(forKey:url:) moves and writes tile files synchronously — call it off the main thread"
        )
        let mutationToken = mutationToken(forKey: key)
        // Saved already, or browsed and in the wrong tier: no second request
        // either way.
        if promoteCachedTile(forKey: key) { return true }

        // Before the network, or a download at the ceiling would fetch every
        // remaining tile and discard it, which is the traffic the limit exists
        // to prevent.
        guard !isDurableLimitReached(forKey: key) else {
            return false
        }

        let decision = networkDecision(for: .speculative)
        guard decision.isAllowed else {
            return false
        }
        // Provisional is no coverage to save.
        guard let fetched = await fetchTileOnce(forKey: key, url: url), !fetched.isProvisional else { return false }
        // The shared fetch runs on after a stopped download, because the map
        // may be waiting on the same key. A stopped caller must not file the
        // bytes: no claim would ever name them, and they would count against
        // the provider's ceiling.
        guard !Task.isCancelled else { return false }
        return storeFetchedTileDurably(fetched, forKey: key, token: mutationToken)
    }

    /// One request per key, however many callers ask at once: the first starts
    /// it and the rest await it. Where the bytes are filed is each caller's
    /// business.
    ///
    /// The task clears its own entry, so a finished one is never handed out and
    /// a later caller never starts a second beside a running one.
    private func fetchTileOnce(forKey key: String, url: URL) async -> FetchedTile? {
        let fetch = inFlightFetches.withLock { tasks -> Task<FetchedTile?, Never> in
            if let existing = tasks[key] { return existing }
            let task = Task { [weak self] () -> FetchedTile? in
                guard let self else { return nil }
                // A downloaded country may hold the tile and wait only for its
                // heights.
                var fetched = await countryTileWithFetchedHeights(forKey: key)
                if fetched == nil { fetched = await fetchTile(forKey: key, url: url) }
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
    /// A durable write here refreshes coverage already counted, so it adjusts
    /// the provider's total by what changed and never asks
    /// ``reserveDurableBytes(forKey:byteCount:)``: a refusal would blank a tile
    /// the hiker is looking at. The ceiling gates new durable tiles alone, and
    /// ``enforceDurableByteLimits()`` corrects a store over it. `.atomic`, so
    /// an app killed mid-write still has a whole tile.
    func storeFetchedTile(
        _ fetched: FetchedTile,
        forKey key: String,
        in tier: StorageTier,
        token: MutationToken
    ) -> Bool {
        let paths = filePaths(forKey: key)
        let name = diskName(for: key)
        let destination = tier == .durable ? paths.durable : paths.cached
        return mutationVersions.withLock { versions in
            guard token == Self.mutationToken(forName: name, in: versions) else { return false }
            let previousBytes = tier == .durable ? fileSize(destination) : 0
            do {
                try fetched.data.write(to: destination, options: .atomic)
                if tier == .durable {
                    adjustDurableBytes(
                        forProviderID: Self.providerID(forKey: key),
                        by: Int64(fetched.data.count) - previousBytes
                    )
                }
            } catch {
                logFileError(error, operation: "write cached tile", url: destination)
            }
            // A download sharing this fetch may have filed the same bytes
            // durably.
            discardRedundantCachedCopy(forKey: key)
            cacheInMemory(fetched.image, storedAt: Date(), forKey: key)
            return true
        }
    }

    private func storeFetchedTileDurably(
        _ fetched: FetchedTile,
        forKey key: String,
        token: MutationToken
    ) -> Bool {
        let byteCount = Int64(fetched.data.count)
        let name = diskName(for: key)
        // Outside the lock, since the first measurement walks the durable
        // directory.
        guard reserveDurableBytes(forKey: key, byteCount: byteCount) else { return false }
        let stored = mutationVersions.withLock { versions in
            guard token == Self.mutationToken(forName: name, in: versions) else { return false }
            // Asked again under the lock, which a trim can hold for a while: a
            // download stopped while it waited must file nothing.
            guard !Task.isCancelled else { return false }
            cacheInMemory(fetched.image, storedAt: Date(), forKey: key)
            return writeDurable(fetched.data, forKey: key)
        }
        if !stored { releaseDurableBytes(forKey: key, byteCount: byteCount) }
        return stored
    }

    private static let httpSuccessRange = 100 * 2..<100 * 3

    /// One tile off the network, validated and decoded, with nothing written.
    /// Go through ``fetchTileOnce(forKey:url:)``.
    private func fetchTile(forKey key: String, url: URL) async -> FetchedTile? {
        // A provider drawn from vector tiles asks the tile server first, and
        // comes down to the raster template below when that brings nothing. Not
        // when the device is offline, nor when the server is failing over a
        // saved copy, which stays the tile rather than be replaced for a week
        // by the template's.
        switch await vectorTiles?.drawing(forKey: key) {
        case let .png(drawn):
            if let image = TileImage(data: drawn) { return FetchedTile(data: drawn, image: image) }
        case let .provisional(drawn):
            if let image = TileImage(data: drawn) { return FetchedTile(data: drawn, image: image, isProvisional: true) }
        case .unavailable where hasSavedCopy(ofKey: key), .offline:
            return nil
        case .fallBack, .unavailable, nil:
            // The template's tiles are another map's, so the load fails and is
            // tried again.
            guard TileProvider.fallsBackToRasterTiles(forKey: key) else { return nil }
        }
        // A deadline stands for its URL, whichever style asks: the comparison
        // style asks the very URL the vector style falls back to. Also what
        // holds back a download, which does not come through `requestTile`.
        if retryDeadline(for: url) != nil {
            #if DEBUG
            Self.logger.debug("Withheld tile \(key, privacy: .public): retry-after")
            #endif
            return nil
        }
        #if DEBUG
        Self.logger.debug("Requesting tile \(key, privacy: .public) from \(url.redactedForLogging, privacy: .public)")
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
                    + " (\(data.count)b) from \(url.redactedForLogging)"
                Self.logger.error("\(tileErrMsg, privacy: .public)")
                #endif
                return nil
            }
            guard let image = TileImage(data: data) else {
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
            return FetchedTile(data: data, image: image)
        } catch {
            #if DEBUG
            let reqErr = error.localizedDescription
            Self.logger.error("Tile \(key, privacy: .public) request failed: \(reqErr, privacy: .public)")
            #endif
            return nil
        }
    }

    /// Moves the browsing copy of a tile into durable storage, bytes unchanged.
    /// Used by ``AutoSaveTileStore`` for tiles already drawn, and by a
    /// download.
    ///
    /// Returns whether the tile is durably stored, including when it already
    /// was, which is what lets a second hike over the same ground claim the
    /// first one's tiles. Refuses at the provider's
    /// ``TileProvider/durableQuota``: the tile keeps its browsing copy, and the
    /// caller gives its claim back.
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
        // Bytes already durable are already counted, so nothing is reserved.
        // Checked before the lock, because the reservation below may walk the
        // directory.
        if storedModificationDate(for: paths.durable, in: .durable) != nil {
            let name = diskName(for: key)
            return mutationVersions.withLock { _ in
                // What is left is which copy the durable tier should hold.
                if !adoptNewerCachedCopy(cached: paths.cached, durable: paths.durable, diskName: name) {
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

        let byteCount = fileSize(paths.cached)
        guard reserveDurableBytes(forKey: key, byteCount: byteCount) else { return false }

        // `alreadyDurable` gives the reservation back: another writer's bytes
        // are counted already.
        enum Outcome { case alreadyDurable, failed, stored }

        let outcome = mutationVersions.withLock { _ -> Outcome in
            // Re-checked under the lock, because two writers racing one key can
            // both pass the check above, and the clear below would delete the
            // tile the other one wrote.
            if storedModificationDate(for: paths.durable, in: .durable) != nil {
                discardRedundantCachedCopy(forKey: key)
                return .alreadyDurable
            }
            do {
                // `moveItem` refuses to overwrite.
                _ = removeItemIgnoringNotFound(
                    at: paths.durable,
                    operation: "replace durable tile"
                )
                try FileManager.default.moveItem(at: paths.cached, to: paths.durable)
                return .stored
            } catch {
                // Another writer may have produced the durable copy, which is a
                // save too.
                if storedModificationDate(for: paths.durable, in: .durable) != nil {
                    discardRedundantCachedCopy(forKey: key)
                    return .alreadyDurable
                }
                #if DEBUG
                Self.logger.debug(
                    // swiftlint:disable:next line_length
                    "No cached tile to save for \(key, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                #endif
                return .failed
            }
        }

        switch outcome {
        case .stored:
            return true
        case .alreadyDurable:
            releaseDurableBytes(forKey: key, byteCount: byteCount)
            return true
        case .failed:
            releaseDurableBytes(forKey: key, byteCount: byteCount)
            return false
        }
    }

    /// Removes expired tiles from the browsing tier, and any browsing copy of a
    /// tile stored durably too. Runs at launch.
    ///
    /// Durable tiles are not swept by age
    /// (``storedModificationDate(for:in:referenceDate:)``). What bounds them
    /// goes by what a hike claims, or by a provider's ceiling.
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
            mutationVersions.withLock { _ in
                let name = file.lastPathComponent
                let isDuplicate = durableNames.contains(name)
                guard isStale(file) || isDuplicate else { return }
                // A duplicate whose browsing copy is the newer is promoted, not
                // dropped.
                if isDuplicate,
                   adoptNewerCachedCopy(
                       cached: file,
                       durable: durableDirectory.appendingPathComponent(name),
                       diskName: name
                   ) {
                    removed += 1
                    return
                }
                if remove(file) { removed += 1 }
            }
        }

        return removed
    }

    /// Writes freshly fetched bytes straight to durable storage, for a
    /// download.
    private func writeDurable(_ data: Data, forKey key: String) -> Bool {
        do {
            try data.write(to: filePaths(forKey: key).durable, options: .atomic)
            // The map may have filed the same tile in the browsing tier
            // meanwhile.
            discardRedundantCachedCopy(forKey: key)
            return true
        } catch {
            #if DEBUG
            let saveErrDesc = error.localizedDescription
            Self.logger.error("Save tile \(key, privacy: .public) failed: \(saveErrDesc, privacy: .public)")
            #endif
            return false
        }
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
