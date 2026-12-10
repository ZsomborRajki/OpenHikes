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

/// A network-policy listener. Renderers adopt this to retry tiles once
/// interactive fetching becomes allowed; the callback always lands on the
/// main queue.
///
/// `Sendable` because ``TileCache`` holds these across the network monitor's
/// queue and the main thread: the notification is raised off-main and
/// delivered on-main, so the reference itself crosses an isolation boundary
/// even though every call to it lands on the main thread.
protocol TileCacheObserver: AnyObject, Sendable {
    func tileCacheDidUnblockInteractiveFetches()
}

/// Caches map tiles in memory (`NSCache`) and on disk, fetching missing tiles
/// over the network. Safe to call from any thread/task.
///
/// `@unchecked` because of `memory`: `NSCache` is thread-safe but is not
/// declared `Sendable` by the SDK, and there is no Swift-native equivalent
/// with cost-based eviction to replace it. Every other stored property is
/// either immutable or a `Mutex`, and so `Sendable` on its own — the
/// annotation covers the `NSCache` and nothing else.
nonisolated final class TileCache: @unchecked Sendable {
    static let shared = TileCache(
        // No suite reaches the tile server, UI tests included, as none reaches
        // the hiking-routes squares: a suite draws the raster tiles it always
        // has. The App Store frames alone ask for it by name. See *Tiles* in
        // `AGENTS.md`.
        vectorArchives: VectorTileArchives.forThisLaunch(),
        // The downloaded countries, which the countries' model opens into
        // this. A suite's cache has none, as it has no vector source.
        countryArchives: AppLaunchEnvironment.isRunningTests ? nil : .shared,
        // The heights a map that shades its relief is drawn with, which no
        // suite reaches either.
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

    /// One tile in memory: the decoded image, plus what the tier needs to
    /// decide whether it may still be served and what it costs.
    ///
    /// The `Sendable` conformance is declared at file scope below, because
    /// which form is honest depends on the platform — `UIImage` is declared
    /// `NS_SWIFT_SENDABLE` and `NSImage` is not. Either way a decoded tile is
    /// never mutated after construction.
    final class MemoryTile {
        let image: TileImage
        let storedAt: Date
        /// When this entry was admitted as *stale durable coverage* rather than
        /// as a current tile, if it was.
        ///
        /// A tile is admitted this way when the map draws it ahead of its
        /// refresh, and when a load that answers once has run out of ways to
        /// refresh it. So is a tile drawn without the vector extras the
        /// server failed to give, which is on no disk, so that it is drawn
        /// again within the interval. Either way it then answers reads for
        /// ``TileCache/staleCoverageRecheckInterval`` rather than being turned
        /// away by the TTL like everything else here. Both halves are load
        /// bearing: `draw` paints only what this tier holds, so coverage kept
        /// out of it cannot appear on screen at all — and a miss on a tile the
        /// load path reports as loaded is a draw/load loop, one pass per tile
        /// per pass, forever. The interval is what stops that becoming a
        /// permanent answer instead.
        let servedStaleAt: Date?
        /// What this entry costs the memory tier — see
        /// ``TileCache/decodedByteCost(of:)``. Computed once, at insertion.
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
    /// **A refresh deadline, not a deletion deadline.** The policy asks that a
    /// tile this old not be *reused as current* without asking the server
    /// again; it does not ask that the bytes be unlinked at seven days, and the
    /// two are only the same thing for cache. For durable coverage they are
    /// opposites: a hiker who saved a map the week before a trip has no
    /// signal to re-ask with, and deleting on their behalf leaves them with a
    /// blank map instead of an old one. So this expires the browsing tier
    /// outright, and for the durable tier it decides only *when to try* — see
    /// ``storedModificationDate(for:in:referenceDate:)`` and
    /// ``loadTileResult(forKey:url:purpose:)``.
    static let tileExpirationInterval: TimeInterval = 7 * 24 * 60 * 60

    /// The decoded bytes the memory tier holds on top of the tiles the map is
    /// drawing (``memoryBudget``), and all it holds before the map draws.
    ///
    /// 512 tiles, at the 256 KB every raster provider actually serves, or 128
    /// of the 1 MB tiles drawn from vector tiles. That was the whole ceiling
    /// once, argued from a phone held flat, where a screenful is eight or so
    /// tiles; a tilted map in a big window draws more than it, and a tier
    /// below what the map draws reloads tiles without end (see
    /// `TileMemoryBudget.swift`). As headroom it keeps what it was for: the
    /// level either side of the one being read stays resident for the zoom
    /// back, and the lower-zoom ancestors the overzoom fallback draws while
    /// children load are never the thing evicted.
    ///
    /// A ceiling, not a reservation — a session reaches it only after
    /// sustained browsing, and `NSCache` evicts under memory pressure before
    /// the app is the one killed for it. What the ceiling buys on the way
    /// there is refetches not made over a connection a hiker may not have.
    ///
    /// The tier was previously bounded only by `countLimit = 1_024`, an
    /// effective ceiling of 256 MB, in a unit that says nothing about the
    /// resource being spent. That count limit survives as a backstop for
    /// pathologically small tiles; at any real tile size the byte limit is
    /// the one that binds.
    static let memoryByteLimit = 64 * 2 * 1024 * 1024

    /// The memory tier's ceiling, fitted to the tiles the map is drawing. See
    /// ``noteDrawn(_:at:)`` and `TileMemoryBudget.swift`.
    let memoryBudget = Mutex(TileMemoryBudget(headroom: TileCache.memoryByteLimit, ceiling: TileCache.memoryCeiling))

    // swiftlint:disable:next legacy_objc_type
    let memory = NSCache<NSString, MemoryTile>()
    let directory: URL
    /// Durable (non-purgeable) store for tiles the user has explicitly chosen to
    /// keep, e.g. via ``AutoSaveTileStore``. Unlike `directory`, this lives under
    /// Application Support, so it survives OS storage-pressure cache eviction.
    let durableDirectory: URL
    private let session: URLSession
    /// Draws the tiles of the providers that have a ``VectorTileSource``, or
    /// `nil` when none does. Shares ``session``. See
    /// `TileCache+VectorDrawing.swift`.
    let vectorTiles: VectorTileClient?
    /// Draws the same providers' tiles out of the downloaded countries, or
    /// `nil` when none is drawn from vector tiles or no countries were given.
    let countryTiles: OfflineCountryDrawing?

    /// Live network conditions, updated by `NWPathMonitor`. Tile loads short-
    /// circuit on these, so an offline app doesn't fire (and log) a doomed
    /// request for every visible tile — and a metered or Low Data Mode
    /// connection doesn't quietly become the most expensive part of a hike.
    let conditions = Mutex(TileNetworkConditions())

    /// Stale saved coverage admitted to the memory tier before this moment may
    /// no longer answer for it.
    ///
    /// Moved forward whenever interactive fetching becomes allowed again. The
    /// entries it governs were admitted ahead of a refresh or because nothing
    /// could refresh them, and the event that makes a refresh possible is the
    /// event that should retire them: renderers answer the same notification
    /// with a redraw, `draw` consults ``memoryImage(forKey:referenceDate:)``
    /// first, and entries still standing there would answer it. A hiker who
    /// regains signal over a map they are not panning would go on being shown
    /// week-old ground, with nothing scheduled to ask again.
    let staleCoverageInvalidatedAt = Mutex(Date.distantPast)

    var isOnline: Bool { conditions.withLock { $0.isOnline } }
    var networkConditions: TileNetworkConditions { conditions.withLock { $0 } }

    /// Reads the device's power state for the fetch policy. See `init`.
    let readPower: @Sendable () -> PowerState

    /// Network fetches currently in flight, keyed by cache key.
    ///
    /// The map and the bulk downloader reach the network through different
    /// entry points — ``loadTile(forKey:url:purpose:)`` and
    /// ``saveTileDurably(forKey:url:)`` — so downloading the area you're
    /// looking at had both asking the provider for every tile independently.
    /// That doubles the request load on servers whose usage policies are the
    /// reason this app has an auto-save mechanism at all.
    ///
    /// Keyed by cache key rather than URL: the key is what both callers already
    /// agree identifies a tile, and it's what the tiers file it under.
    private let inFlightFetches = Mutex([String: Task<FetchedTile?, Never>]())

    /// Internal rather than private: `TileCache+DiskReads.swift` publishes through
    /// the same ordering, and `private` in an extension is file-scoped.
    struct MutationToken: Equatable {
        let global: UInt64
        let name: UInt64
    }

    /// Orders disk/memory writes against explicit deletion. A fetch captures
    /// a token before awaiting the network; deleting that tile invalidates the
    /// token so the late response cannot put the tile back. Keyed by disk
    /// name — see ``MutationVersions/names``.
    let mutationVersions: Mutex<MutationVersions>

    /// Deletes a tile and invalidates its token under **one** acquisition of
    /// ``TileCache/mutationVersions``.
    ///
    /// Bump-then-delete together is the whole point, and it is what stops a
    /// fetch that took its token before the deletion from writing the tile
    /// back after it. Doing the two under separate acquisitions reintroduces
    /// exactly the interleaving the lock exists to forbid — see *Types that
    /// should not become actors* in `AGENTS.md` for why
    /// this is a `Mutex` and not an actor.
    ///
    /// The bump is **this tile's own row** — its file name — and never the
    /// epoch. A reclaim or a trim runs while the map is being browsed, and
    /// bumping the epoch per tile made every unrelated in-flight fetch throw
    /// away a correct response, once per tile deleted: five hundred discarded
    /// responses over a five-hundred-tile trim. The file's own name is the
    /// row's key, so no reverse mapping is needed to say which tile went; see
    /// ``TileCache/MutationVersions/names``.
    ///
    /// - Returns: Whether the file was removed, which is what a caller adds
    ///   the tile's size to its freed total on. A file already gone is `false`
    ///   and costs nothing — its bytes were not this pass's to count.
    func removeTileInvalidatingToken(at url: URL, operation: String) -> Bool {
        mutationVersions.withLock { versions -> Bool in
            guard removeItemIgnoringNotFound(at: url, operation: operation) else {
                return false
            }
            versions.invalidate(url.lastPathComponent)
            return true
        }
    }

    /// Weakly-held network-policy listeners. A boxed array keeps the reference
    /// weak so a deallocated renderer drops out without unregistering.
    struct WeakObserver: Sendable { weak var value: TileCacheObserver? }

    let observers = Mutex([WeakObserver]())

    let monitor = NWPathMonitor()
    private let monitorsNetwork: Bool

    /// Durable bytes held per ``DurableTileQuota/id``, for the providers whose
    /// terms cap them — keyed by quota rather than provider, so every style one
    /// licence covers adds to one total. Measured lazily by one directory walk
    /// and maintained incrementally after; see `TileCache+DurableQuota.swift`.
    ///
    /// Its own lock rather than a field under `mutationVersions`: the walk that
    /// fills it must not happen with that lock held, for the same reason
    /// `trimCache` does not enumerate under it. Where both are taken,
    /// `mutationVersions` is the outer one — never the reverse.
    let durableQuotaBytes = Mutex<[String: Int64]>([:])
    /// See the `durableByteLimitScale` parameter on ``init``.
    let durableByteLimitScale: Double

    /// Deadlines tile servers have asked for through `Retry-After`, read back
    /// by the renderer when the load they belong to fails. See
    /// ``TileRetryAdvice``.
    let retryAdvice = Mutex(TileRetryAdvice())

    /// The subdirectory names for the two tiers, under whichever roots they
    /// end up in — so a test cache lays its files out exactly as the app's does.
    private static let cacheDirectoryName = "OSMTiles"
    private static let durableDirectoryName = "OSMTilesSaved"

    /// - Parameters:
    ///   - storageRoot: parent of both tiers. `nil` — the app — puts the
    ///     browsing tier under `Caches`, where the OS may reclaim it, and the
    ///     durable tier under `Application Support`, where it may not. A test
    ///     passes one temporary directory so it isn't sharing the real pair
    ///     with every other suite in the process.
    ///   - sessionConfiguration: `nil` builds the standard one. A test passes
    ///     a configuration carrying a `URLProtocol` stub, so no request leaves
    ///     the process and every response is chosen by the test. The headers
    ///     and connectivity policy below are applied either way, so what the
    ///     stub sees is what a tile server would have.
    ///   - monitorsNetwork: `false` leaves reachability wherever
    ///     `setReachable(_:)` puts it, so a test isn't at the mercy of the
    ///     machine's own connection.
    ///   - mutationKeyLimit: how many per-tile deletion versions are held
    ///     before the table is compacted. A test lowers it to reach
    ///     compaction in a handful of deletions.
    ///   - readPower: how the fetch policy learns whether the device is
    ///     conserving. Injected rather than read from ``PowerState/current``
    ///     directly because that snapshot is process-wide: a suite that
    ///     published a Low Power Mode reading would otherwise change what
    ///     every other suite running beside it decided about the network.
    ///   - vectorArchives: what the providers whose tiles are drawn from a
    ///     vector archive are drawn from. `nil` — the default, and every
    ///     suite's unless it asks — fetches every tile from its raster template.
    ///   - countryArchives: the downloaded countries those providers' tiles
    ///     are drawn from before any server is asked. `nil` — the default —
    ///     draws nothing from them.
    ///   - relief: where the heights are read for the providers that shade
    ///     their relief. `nil` — the default — draws them without it.
    ///   - durableByteLimitScale: shrinks every provider's durable ceiling by
    ///     this factor. `1` — the app — enforces the real figure the terms
    ///     set; a test passes something tiny so it can reach the ceiling with
    ///     a handful of tiles instead of a hundred megabytes. Scaled rather
    ///     than replaced, so a provider whose terms set no ceiling still has
    ///     none.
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
        // A secondary backstop, kept for the pathological case of very small
        // tiles. The byte limit is what binds at any real tile size.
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

/// One tile off the network: the bytes exactly as served, plus the decoded
/// image, on its way to whichever tier the caller decided it belongs in.
///
/// At file scope rather than nested inside ``TileCache`` only so the
/// conditional conformance below can name it. Top-level `private` is the same
/// visibility a nested `private` gave it: nothing outside this file sees it.
struct FetchedTile {
    let data: Data
    let image: TileImage
    /// A tile drawn without the vector extras the server failed to give:
    /// drawn, and filed in neither tier. See ``VectorTileClient/Drawing``.
    var isProvisional = false
}

#if canImport(UIKit)
// Checked, because `UIImage` is declared `NS_SWIFT_SENDABLE`, so the compiler
// reads these types' stored properties rather than taking an `@unchecked` at
// its word. Note this says nothing about ``TileCache`` itself, which stays
// unchecked for its `NSCache`.
extension TileCache.MemoryTile: Sendable {}
extension FetchedTile: Sendable {}
#elseif canImport(AppKit)
// `NSImage` carries no such declaration, so this branch keeps the unchecked
// form on the argument the types have always rested on: a tile is decoded
// before it is boxed and never written to again. Nothing builds this today —
// verify it before an AppKit target is taken seriously.
extension TileCache.MemoryTile: @unchecked Sendable {}
extension FetchedTile: @unchecked Sendable {}
#endif

nonisolated extension TileCache {

    /// Loads a tile for display — memory, then disk (ephemeral, then durable),
    /// then the network — populating the faster tiers as it goes, and reports
    /// which of those answered.
    ///
    /// Most callers want ``loadTile(forKey:url:purpose:)``, which keeps only
    /// the image. The overlay needs the rest: whether a missing image is a
    /// request that failed or one the policy never allowed, because only the
    /// first is a tile server misbehaving and only the first earns a backoff.
    ///
    /// The browsing path: a tile fetched to draw the map is cached where the OS
    /// may reclaim it, which is the right trade for something nobody asked to
    /// keep. Tiles that *are* meant to survive go through
    /// ``saveTileDurably(forKey:url:)`` or ``promoteCachedTile(forKey:)``.
    ///
    /// **Saved coverage is served stale rather than not at all.** A durable
    /// tile past ``tileExpirationInterval`` is refreshed if a request is
    /// allowed and lands, and answered as it is if either of those fails.
    /// Nothing on this path unlinks the saved bytes to make room for a
    /// replacement that may never arrive: the old copy is overwritten by
    /// ``storeFetchedTile(_:forKey:in:token:)``'s atomic write or not at all.
    /// This is what stops a map downloaded a week before a trip from being
    /// blank on the trail, and it keeps the hike's `offlineDownloads` claim
    /// true rather than describing bytes that were deleted at launch.
    ///
    /// **Refreshed before it is answered, which the map no longer waits for.**
    /// One answer per tile is what a caller that draws once needs: a Settings
    /// card composes four tiles and is done with them. But the refresh is a
    /// request, the map makes its requests under ``TileLoadGate`` slots, and
    /// a slot is held for as long as a server takes to answer. With no
    /// timeout of its own, a request on one bar on a ridge is given sixty
    /// seconds between bytes before it fails, so slow requests for the tiles
    /// around it could hold every slot, and the refresh would wait for one
    /// and then take as long again. Saved coverage asked for through here was
    /// off the map for all of that, and a map downloaded more than a week
    /// before a hike is that coverage throughout. The map redraws a tile
    /// whenever better bytes arrive, so it does not wait: it draws the saved
    /// copy at once, through ``loadStoredTileResult(forKey:)``, and has it
    /// refreshed behind the drawn copy by
    /// ``refreshStaleTileResult(forKey:url:)``. That is the same request at
    /// the same priority, written back over the same file.
    ///
    /// `@concurrent` rather than plain `nonisolated`: everything below the
    /// first memory hit is synchronous disk work, and an `async` function that
    /// inherits its caller's isolation would run all of it on the main actor
    /// for any caller that happens to be there. A render miss must not become
    /// main-thread I/O, so the hop is in the callee rather than trusted to
    /// every call site.
    /// - Parameter purpose: whether the map is drawing this tile now, which is
    ///   what ``TileNetworkPolicy`` weighs against the connection's cost.
    ///   Defaults to `.interactive`, because the only caller that isn't is the
    ///   bulk downloader, and it goes through `saveTileDurably` anyway.
    @concurrent
    func loadTileResult(
        forKey key: String,
        url: URL,
        purpose: TileFetchPurpose = .interactive
    ) async -> TileLoadResult {
        assertOffMainThread(
            "loadTileResult(forKey:url:purpose:) stats and reads tile files synchronously — call it off the main thread"
        )
        let mutationToken = mutationToken(forKey: key)
        let stored = lookUpStoredTile(forKey: key, token: mutationToken)
        if let answer = stored.answer { return answer }
        return await requestTile(
            forKey: key,
            url: url,
            purpose: purpose,
            after: stored,
            answeringWithStaleCoverage: stored.hasStaleCoverage,
            token: mutationToken
        )
    }

    /// The half of ``loadTileResult(forKey:url:purpose:)`` that needs no tile
    /// server: the memory tier, then a current copy on disk, then saved
    /// coverage past its age. That last is published to the memory tier,
    /// marked as stale, and answered as ``TileLoadResult/stale(_:)``, so the
    /// map draws it now and asks ``refreshStaleTileResult(forKey:url:)`` for
    /// the refresh. So is a downloaded country's tile whose relief is still
    /// waiting for heights to be fetched: the country's map is drawn now,
    /// and the refresh fetches the heights (`TileCache+VectorDrawing.swift`).
    /// `nil` when only a request could answer: a tile on no
    /// disk, or saved bytes that can no longer be read or were deleted as
    /// they were read, which the full load deals with as it always has.
    ///
    /// Never opens a connection, which is what lets the map ask it before it
    /// waits for a ``TileLoadGate`` slot; see ``CachingTileOverlayRenderer``.
    /// `@concurrent` for the full load's reason.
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

    /// The refresh ``loadStoredTileResult(forKey:)`` leaves to the map for
    /// saved coverage it answered stale: the request the full load makes
    /// before it answers, made after the saved copy is drawn.
    ///
    /// The memory tier is passed over, because the stale copy published there
    /// would answer it. The disk is asked again, because another load may
    /// have refreshed the tile while this one waited for its slot. A fresh
    /// tile goes back into the tier the stale one was in, written atomically
    /// over it. Otherwise this answers with what the request came to —
    /// `.failed` for a request that failed or a `Retry-After` that withheld
    /// it, `.suppressed` for one the policy refused — and not with the saved
    /// copy, which is drawn already. The outcome is what the renderer backs
    /// off on.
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
            purpose: .interactive,
            after: stored,
            answeringWithStaleCoverage: false,
            token: mutationToken
        )
    }

    /// The half of a load that needs a tile server: the network policy, any
    /// `Retry-After` standing for the key, then one request, written back to
    /// the tier `stored` found the key in and published to memory.
    ///
    /// `answeringWithStaleCoverage` is what tells the two callers apart. The
    /// full load answers a request that brings nothing with the saved copy
    /// past its age, where there is one, because it has no other answer to
    /// give. The map's refresh answers with what the request came to: its
    /// saved copy is drawn already, so the outcome is the only news.
    private func requestTile(
        forKey key: String,
        url: URL,
        purpose: TileFetchPurpose,
        after stored: StoredTileLookup,
        answeringWithStaleCoverage: Bool,
        token: MutationToken
    ) async -> TileLoadResult {
        // Asked once, and the one answer given to both halves of the load.
        // A country's tile that is short of its heights waits for them only
        // if a request may follow, and asked twice, the network could say
        // yes to the wait and no to the request: a tile the country holds,
        // answered with nothing.
        let decision = networkDecision(for: purpose)
        // A downloaded country holds the tile: drawn with no connection, which
        // is the point of having downloaded it. See `TileCache+VectorDrawing.swift`.
        let held = countryTile(forKey: key, wasDurable: stored.wasDurable, token: token, mayFetch: decision.isAllowed)
        if let held { return held }
        // Offline, metered, or asked to conserve: the tile isn't cached and
        // opening a connection for it is either doomed or unwanted. Return
        // without requesting so we don't spam failing loads for every visible
        // tile, and carry the reason down so the refusal is named rather than
        // silent.
        guard decision.isAllowed else {
            #if DEBUG
            Self.logger.debug(
                "Skipped tile \(key, privacy: .public): \(decision.reason ?? "", privacy: .public)"
            )
            #endif
            // Saved coverage stands in where there is any: a week-old tile of a
            // valley is the same valley, a blank square is not, and the phone
            // that can't refresh it is the phone least able to do without it.
            return withheldFetch(
                forKey: key,
                reason: decision.reason ?? "unknown",
                hasStaleCoverage: answeringWithStaleCoverage,
                token: token,
                otherwise: .suppressed
            )
        }

        // A 429 or an overloaded 503 named its own deadline for the URL it
        // answered, and stale coverage is the one thing that can reach the
        // network with nothing holding it back. The full load answers with
        // the saved copy as `.loaded`, so the renderer records a success,
        // clears its failure log, and never feeds that deadline into the
        // backoff built to honour it. The memory entry then expires on
        // ``staleCoverageRecheckInterval`` and the tile is asked for again —
        // five minutes into a fifteen-minute `Retry-After`,
        // which on OSM's community-funded servers is the request pattern that
        // header exists to stop. Honoured here instead, for every caller, and
        // the saved bytes are drawn for as long as it stands. With no coverage
        // to draw this is `.failed`, which is the same miss the server itself
        // would have produced, so the renderer records it and reads the
        // deadline as its floor as usual. The map's refresh is `.failed` here
        // either way, since its copy is drawn already, and its own backoff
        // reads the same floor. A provider drawn from vector tiles asks the
        // OpenHikes tile server first, whatever the raster template said, so
        // a tile is drawn as soon as that server can draw it, and the
        // deadline is honoured on the way to the template, in `fetchTile`.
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
            // The refresh was allowed and still didn't land — a timeout, a 500,
            // a captive portal. The saved bytes were never unlinked to make
            // room for it, so they are still here to draw.
            if answeringWithStaleCoverage,
               let stale = staleCoverage(forKey: key, reason: "refresh-failed", token: token) {
                return .loaded(stale)
            }
            return .failed
        }
        // Drawn without the vector extras the server failed to give: shown,
        // and written to neither tier, so the tile is drawn again once its
        // memory entry lapses rather than filed for a week without them. A
        // saved copy it would have replaced stays on disk as it was.
        if fetched.isProvisional {
            return publishProvisionalTile(fetched.image, forKey: key, token: token) ? .loaded(fetched.image) : .failed
        }
        // Back into the tier it came from. A tile that was durable is offline
        // coverage some hike is counting on; writing its replacement to the
        // browsing tier instead would leave the manifest still claiming it while
        // the OS is free to reclaim it — and, before this wrote to one tier
        // rather than always to `directory`, left the expired durable copy
        // sitting alongside the new one as a second file for the same key.
        guard storeFetchedTile(
            fetched,
            forKey: key,
            in: stored.wasDurable ? .durable : .browsing,
            token: token
        ) else { return .failed }
        return .loaded(fetched.image)
    }

    /// Fetches a tile straight into durable storage — the bulk-download path.
    ///
    /// The counterpart to ``loadTile(forKey:url:purpose:)``: same network fetch, but the
    /// bytes land where the OS can't reclaim them. A download is coverage the
    /// user explicitly asked for, and `Caches` is the first thing purged under
    /// storage pressure — a tile evicted from under a saved hike is offline
    /// coverage that silently isn't there when they're out of signal.
    ///
    /// Returns whether the tile is durably saved once this returns.
    ///
    /// `@concurrent` for the same reason as ``loadTile(forKey:url:purpose:)``:
    /// the move and the write are synchronous, so the hop belongs here.
    @concurrent
    @discardableResult func saveTileDurably(forKey key: String, url: URL) async -> Bool {
        assertOffMainThread(
            "saveTileDurably(forKey:url:) moves and writes tile files synchronously — call it off the main thread"
        )
        let mutationToken = mutationToken(forKey: key)
        // Already saved by an earlier download or by auto-save, or already
        // browsed and so sitting on disk in the wrong tier: either way, no
        // reason to ask the tile server for a second copy.
        if promoteCachedTile(forKey: key) { return true }

        // At the provider's durable ceiling the fetch below could only be
        // thrown away again, so stop before it reaches the network rather than
        // after. Without this a download at the cap would fetch every one of
        // its remaining tiles and discard each — the exact traffic the
        // provider's limit exists to prevent.
        guard !isDurableLimitReached(forKey: key) else {
            return false
        }

        let decision = networkDecision(for: .speculative)
        guard decision.isAllowed else {
            return false
        }
        // A drawing provisional on the vector extras is no coverage to save.
        guard let fetched = await fetchTileOnce(forKey: key, url: url), !fetched.isProvisional else { return false }
        // The shared fetch runs in a task of its own, which a stopped
        // download's cancellation never reaches, and it keeps running because
        // the map may be waiting on the same key. What a stopped caller must
        // not do is file the bytes: a tile no claim will ever name would sit
        // in the durable tier against the provider's ceiling until a trim
        // over that ceiling found it (#1825).
        guard !Task.isCancelled else { return false }
        return storeFetchedTileDurably(fetched, forKey: key, token: mutationToken)
    }

    /// One tile off the network per key, however many callers ask at once.
    ///
    /// The first caller starts the fetch and the rest await its result, so the
    /// map drawing a tile while a download saves it costs the provider one
    /// request instead of two. Each caller still applies its own storage
    /// policy to the bytes that come back — coalescing the *fetch* is the point;
    /// where the tile is filed is the caller's business.
    ///
    /// The entry is cleared by the task itself rather than by the awaiting
    /// callers, so the map can't be left holding a finished task while a later
    /// caller starts a redundant second one.
    private func fetchTileOnce(forKey key: String, url: URL) async -> FetchedTile? {
        let fetch = inFlightFetches.withLock { tasks -> Task<FetchedTile?, Never> in
            if let existing = tasks[key] { return existing }
            let task = Task { [weak self] () -> FetchedTile? in
                guard let self else { return nil }
                // A downloaded country may hold the tile and have been
                // waiting only for the heights its relief is drawn from: see
                // `TileCache+VectorDrawing.swift`.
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

    /// Files freshly-fetched bytes in `tier` and publishes them to memory,
    /// unless the key was deleted while the fetch was in flight.
    ///
    /// A durable write here is a *refresh* of coverage that already exists —
    /// ``loadTile(forKey:url:purpose:)`` only reaches it for a key that was
    /// durable before the fetch — so the provider's total is moved by what
    /// this write actually changes rather than gated by
    /// ``reserveDurableBytes(forKey:byteCount:)``. Reserving would be the
    /// obvious symmetry with ``storeFetchedTileDurably(_:forKey:token:)`` and
    /// is the wrong call: a reservation can refuse, and a refusal here returns
    /// `nil` from a *browse*, so the tile the hiker is looking at goes blank
    /// and the coverage their hike claims is gone for good, on a key whose
    /// bytes were counted against the ceiling a moment earlier. That trades an
    /// accounting drift for a functional regression. The ceiling still gates
    /// every genuinely new durable tile — ``saveTileDurably(forKey:url:)`` and
    /// ``promoteCachedTile(forKey:)`` both reserve — and
    /// ``enforceDurableByteLimits()`` corrects a store that is over it.
    ///
    /// The delta, rather than the tile's whole size, because the destination
    /// usually still holds a counted file: this is the refresh path, and stale
    /// durable coverage is deliberately left on disk until the bytes replacing
    /// it have actually arrived. Adding the full size there would count one
    /// tile twice. The `.atomic` write below is what makes the replacement a
    /// single step, so a hiker who backgrounds the app mid-refresh still has
    /// a whole tile afterwards rather than half of one.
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
            // A download sharing this fetch may have filed the same bytes in
            // durable storage. Durable wins, so reconcile before publishing
            // the memory entry under the same mutation lock.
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
        // Outside the lock, since taking the provider's first measurement
        // walks the durable directory.
        guard reserveDurableBytes(forKey: key, byteCount: byteCount) else { return false }
        let stored = mutationVersions.withLock { versions in
            guard token == Self.mutationToken(forName: name, in: versions) else { return false }
            // Asked again under the lock: a trim or another write can hold it
            // across file operations, and a download stopped while this call
            // waited for it must still file nothing (#1825). The reservation
            // is given back below, as for any write that did not happen.
            guard !Task.isCancelled else { return false }
            cacheInMemory(fetched.image, storedAt: Date(), forKey: key)
            return writeDurable(fetched.data, forKey: key)
        }
        if !stored { releaseDurableBytes(forKey: key, byteCount: byteCount) }
        return stored
    }

    private static let httpSuccessRange = 100 * 2..<100 * 3

    /// One tile off the network, validated and decoded, with nothing written
    /// anywhere — the caller decides which tier it belongs in. Go through
    /// ``fetchTileOnce(forKey:url:)`` rather than calling this directly.
    private func fetchTile(forKey key: String, url: URL) async -> FetchedTile? {
        // A provider drawn from vector tiles asks the tile server first, and
        // comes down to its raster template below whenever that brings nothing,
        // unless the device itself is offline, which the template would be too,
        // or the server is failing over a saved copy, which then stays the tile
        // rather than be replaced for a week by the template's, or the template
        // draws another map than the provider is.
        switch await vectorTiles?.drawing(forKey: key) {
        case let .png(drawn):
            if let image = TileImage(data: drawn) { return FetchedTile(data: drawn, image: image) }
        case let .provisional(drawn):
            if let image = TileImage(data: drawn) { return FetchedTile(data: drawn, image: image, isProvisional: true) }
        case .unavailable where hasSavedCopy(ofKey: key), .offline:
            return nil
        case .fallBack, .unavailable, nil:
            // A map drawn in colors of its own has no raster tiles behind
            // it: the template's are another map's, so the load fails here
            // and is tried again, as it does offline.
            guard TileProvider.fallsBackToRasterTiles(forKey: key) else { return nil }
        }
        // A deadline a raster server named stands for its URL, whichever
        // style is asking: the comparison style asks the very URL the vector
        // style falls back to. A tile the tile server could not draw waits
        // for it here, asking nobody, and a provider drawn from raster tiles
        // alone, which `requestTile` has already held back, is held back
        // here on a download too.
        if retryDeadline(for: url) != nil {
            #if DEBUG
            Self.logger.debug("Withheld tile \(key, privacy: .public): retry-after")
            #endif
            return nil
        }
        #if DEBUG
        Self.logger.debug("Requesting tile \(key, privacy: .public) from \(url.redactedForLogging, privacy: .public)")
        #endif
        // The one request an offline-first app is judged on. Everything else
        // in this file is about *not* reaching here; this is the only place
        // that does.
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse else {
                #if DEBUG
                Self.logger.error("Tile \(key, privacy: .public): response was not HTTP")
                #endif
                return nil
            }
            guard Self.httpSuccessRange.contains(http.statusCode) else {
                // A 429 or an overloaded 503 is the one failure that comes
                // with its own answer to "when should I come back". Filed
                // here, applied by the renderer's existing backoff — nothing
                // in this file waits on it.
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

    /// Moves the browsing cache's copy of a tile into durable storage, keeping
    /// the bytes exactly as the tile server sent them. Used by
    /// ``AutoSaveTileStore`` for tiles the user has already viewed, and so
    /// already fetched through ``loadTile(forKey:url:purpose:)``, which is what put that
    /// cached copy there.
    ///
    /// A move, not a re-encode. Providers serve PNG, which is already both a
    /// lossless and a compact representation of flat-filled, sharp-edged
    /// cartography, so re-encoding buys nothing — and moving the file keeps a
    /// decode and an encode off the drawing path entirely.
    ///
    /// Returns whether the tile is durably stored once this returns — including
    /// when it already was, which is what lets a second hike over the same
    /// ground claim tiles the first one saved.
    ///
    /// Refuses when the ceiling the provider's ``TileProvider/durableQuota``
    /// sets is reached — by this style's tiles and every other it covers.
    /// The tile keeps its browsing-tier copy and still draws; it simply isn't
    /// promoted to coverage. ``AutoSaveTileStore`` treats that refusal exactly
    /// as it treats a missing cached copy — the claim is given back, so the
    /// tile is reconsidered rather than recorded as saved.
    ///
    /// - Parameter racingWriter: **test seam**, like `referenceDate` elsewhere
    ///   in this file. Runs in the window between the two tier checks below —
    ///   the interleaving where another writer promoting the same key moves
    ///   the cached copy out from under this call. Only a scheduler can open
    ///   that window in production, and a test that waits for one to open by
    ///   chance is not a regression test.
    @discardableResult func promoteCachedTile(
        forKey key: String,
        racingWriter: () -> Void = { /* no-op */ }
    ) -> Bool {
        assertOffMainThread(
            "promoteCachedTile(forKey:) stats and moves tile files synchronously — call it off the main thread"
        )
        let paths = filePaths(forKey: key)
        // Bytes already durable are already counted against the ceiling, so
        // this case must not reserve any. Checked before the lock so the
        // reservation below — which may walk the durable directory to take its
        // first measurement — is never taken with `mutationVersions` held.
        if storedModificationDate(for: paths.durable, in: .durable) != nil {
            let name = diskName(for: key)
            return mutationVersions.withLock { _ in
                // Already saved, so nothing here reserves or claims. The only
                // question left is which of the two copies the durable tier
                // should be holding — see
                // ``adoptNewerCachedCopy(cached:durable:diskName:)``.
                if !adoptNewerCachedCopy(cached: paths.cached, durable: paths.durable, diskName: name) {
                    discardRedundantCachedCopy(forKey: key)
                }
                return true
            }
        }
        racingWriter()
        guard storedModificationDate(for: paths.cached, in: .browsing) != nil else {
            // No cached copy is not the same answer as "not saved". A racer
            // promoting the same key moves that copy away, and between the
            // durable check above and this one it can complete the move —
            // leaving this call looking at a key with neither a cached copy
            // nor (as it last looked) a durable one. Reporting `false` there
            // makes ``AutoSaveTileStore`` give back a claim whose bytes are on
            // disk: the tile is saved, the hike no longer owns it, and nothing
            // reconsiders it because the browsing copy it would be re-saved
            // from is gone. The move is a rename, so a missing cached copy
            // means it has already landed.
            return storedModificationDate(for: paths.durable, in: .durable) != nil
        }

        let byteCount = fileSize(paths.cached)
        guard reserveDurableBytes(forKey: key, byteCount: byteCount) else { return false }

        // `alreadyDurable` exists so the reservation this call took is given
        // back: another writer's bytes are already counted, and counting them
        // twice would spend the ceiling on one tile.
        enum Outcome { case alreadyDurable, failed, stored }

        let outcome = mutationVersions.withLock { _ -> Outcome in
            // Re-checked under the lock. The pre-lock check above is only an
            // optimisation — it keeps the measurement walk out of the lock —
            // and two writers racing one key can both pass it. Without this,
            // the destination clear below would delete the durable tile the
            // other writer just wrote, and then report that nothing was saved.
            if storedModificationDate(for: paths.durable, in: .durable) != nil {
                discardRedundantCachedCopy(forKey: key)
                return .alreadyDurable
            }
            do {
                // `moveItem` refuses to overwrite, so clear the destination
                // first. A missing destination is the expected case.
                _ = removeItemIgnoringNotFound(
                    at: paths.durable,
                    operation: "replace durable tile"
                )
                try FileManager.default.moveItem(at: paths.cached, to: paths.durable)
                return .stored
            } catch {
                // Another writer may have produced the durable copy after the
                // checks above. That is still a successful save.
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

    /// Removes expired tiles from the browsing tier, and any browsing-tier copy
    /// of a tile that is also stored durably. Runs at launch.
    ///
    /// **Durable tiles are not swept by age.** They used to be, and that is
    /// what deleted a hiker's saved map on the launch after its seventh day —
    /// before the app had any idea whether the phone could replace it, and
    /// while the hike went on claiming coverage whose bytes were gone. Age
    /// sends a durable tile to be *refreshed* on the next load instead; what
    /// bounds the durable tier is the per-provider ceiling in
    /// `TileCache+DurableQuota.swift`, ``trimCache(claimedBy:limit:)``, and
    /// ``removeTiles(unclaimedBy:)`` — all of which go by what a hike claims
    /// rather than by how old it is.
    ///
    /// The duplicate sweep is what heals an install that already has some: the
    /// write paths no longer produce them, but tiles saved before that stay on
    /// disk in both tiers until something goes looking.
    ///
    /// **Disk only.** This deliberately leaves the memory tier alone. It used to
    /// open with `memory.removeAllObjects()`, before it had looked at a single
    /// date — and since `OpenHikesApp.init` kicks this off at every launch,
    /// that dropped every tile the map had cached in the milliseconds since
    /// launch, which are by definition the ones on screen. All of them were
    /// then re-read from disk at the moment the app is busiest, to answer with
    /// the same images. ``memoryImage(forKey:referenceDate:)`` applies the
    /// same TTL lazily on read, so an expired tile can't be served from memory
    /// either way; the blanket eviction bought nothing and cost a stampede.
    @discardableResult func removeExpiredTiles(referenceDate: Date = Date()) -> Int {
        assertOffMainThread(
            "removeExpiredTiles() enumerates and deletes tile files synchronously — call it off the main thread"
        )

        func isStale(_ file: URL) -> Bool {
            // ``modificationDate(of:)`` rather than a stat of its own, and the
            // half of it that matters here is the cache clear: enumerating
            // with `includingPropertiesForKeys:` caches the modification date
            // on the URL, and `resourceValues` would hand that cached value
            // back — defeating the lock below by answering with a date read
            // before the lock was taken.
            //
            // An unreadable date means an unusable tile, so it is stale. That
            // is this caller's rule and not the helper's, which reports the
            // failure as `nil` on purpose.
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

        // Durable first, so what is stored there is known while walking the
        // browsing tier — where a copy of a durable tile is a duplicate rather
        // than a tile in its own right.
        //
        // No unlinking here, and so no lock: this walk only reads names now.
        // It used to stat and delete under `mutationVersions`, because
        // ``promoteCachedTile(forKey:)`` moves a browsing-tier file into
        // durable storage while holding that lock and could land between the
        // stat and the unlink — the sweep finds a seven-day-stale tile, the
        // hiker re-views it, the promote writes fresh bytes, and the sweep
        // unlinks those. Nothing deletes durable bytes for age any more, so
        // that interleaving no longer has a deletion to race.
        let durableNames = Set(allTileFiles(in: durableDirectory).map(\.lastPathComponent))

        for file in allTileFiles(in: directory) {
            mutationVersions.withLock { _ in
                let name = file.lastPathComponent
                let isDuplicate = durableNames.contains(name)
                guard isStale(file) || isDuplicate else { return }
                // A duplicate whose browsing copy is the *newer* of the two is
                // promoted rather than dropped — the same rule
                // ``promoteCachedTile(forKey:racingWriter:)`` applies, and for
                // the same reason. Either way the browsing tier is one file
                // lighter for it.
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

        // Any adoption above adjusted the durable measurement as it went;
        // everything else that went came out of the browsing tier, which no
        // provider ceiling counts.
        return removed
    }

    /// Writes freshly-fetched bytes straight to durable storage, for the
    /// download path — where there's no cached copy to move.
    private func writeDurable(_ data: Data, forKey key: String) -> Bool {
        do {
            try data.write(to: filePaths(forKey: key).durable, options: .atomic)
            // The map may have written the same tile into the browsing tier
            // while this download was in flight — both writes succeed, and the
            // loser is a second file holding the same bytes under the same key.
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
    /// **At most one of these exists at a time.** The two tiers are where a tile
    /// lives, not two places it lives at once: the same bytes in both would cost
    /// the storage twice and — since both the hike sheet and Settings measure by
    /// key — be *reported* twice on top of that. Every write path below is
    /// responsible for leaving exactly one behind, and the read paths count a
    /// key once regardless, so a duplicate that ever does appear can't inflate a
    /// number the user sees.
    func filePaths(forKey key: String) -> (cached: URL, durable: URL) {
        let name = diskName(for: key)
        return (
            cached: directory.appendingPathComponent(name),
            durable: durableDirectory.appendingPathComponent(name)
        )
    }
}
