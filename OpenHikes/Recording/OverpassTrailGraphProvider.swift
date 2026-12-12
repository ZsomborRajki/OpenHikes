//
//  OverpassTrailGraphProvider.swift
//  OpenHikes
//
//  Bounded OSM trail-graph prefetch and durable cache. Only the map region is
//  sent to Overpass; the recorded trace never leaves the device.
//
//  A provider handed the trail graph's squares asks them first, and Overpass
//  only for a region they cannot answer — see ``TrailGraphSquareLibrary``.
//  Both of a launch's providers are handed the same squares, the graph's
//  archive on the tile server (``RoutingGraphArchive``), which holds what an
//  Overpass answer holds, trails and the roads that join them: see
//  `OpenHikesModel.makeTrailGraphProviders(retryDeadline:)`.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared
import OrderedCollections

nonisolated struct TrailGraphRegion: Codable, Hashable, Sendable {
    let zoom: Int
    let x: Int
    let y: Int
}

nonisolated extension TrailGraphRegion {
    /// The slippy-map tile at `zoom` that `coordinate` is in: its column
    /// wrapped onto the map and its row clamped to it, so a point on an edge
    /// is in the tile east or south of it.
    ///
    /// The one placing. The provider keys its regions by it, and
    /// ``TrailGraphCorridor`` begins and ends its walk through the grid in
    /// the regions it names, so the two cannot disagree about which region a
    /// leg's end is in.
    init(containing coordinate: CLLocationCoordinate2D, zoom: Int) {
        let count = 1 << zoom
        self.init(
            zoom: zoom,
            x: SlippyTileMath.wrap(SlippyTileMath.tileX(coordinate.longitude, z: zoom), to: count),
            y: SlippyTileMath.clamp(SlippyTileMath.tileY(coordinate.latitude, z: zoom), to: count)
        )
    }
}

nonisolated protocol TrailGraphProviding: Sendable {
    func region(
        containing coordinate: CLLocationCoordinate2D
    ) -> TrailGraphRegion?
    func prefetch(around coordinate: CLLocationCoordinate2D) async throws
    func cachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) async throws -> TrailGraph?
    /// Whether every region the coordinates cross is already cached.
    ///
    /// ``cachedGraph(covering:)`` merges whatever happens to be on disk, which
    /// is the right answer while matching a live recording — a partial graph
    /// still snaps the part of the walk it covers. A measurement of the whole
    /// route can't use it blind: a region that was never downloaded is
    /// indistinguishable from a region OSM has nothing in, and reporting the
    /// former as unmapped trail would be a wrong number rather than a missing
    /// one.
    ///
    /// Deliberately has no default implementation. The obvious one — "complete
    /// whenever `cachedGraph(covering:)` answers at all" — is right for a
    /// provider with no per-region cache and quietly wrong for one that has
    /// any, and the wrong answer looks like a plausible number rather than an
    /// error. Providers that keep no cache can return `true` in one line;
    /// making them say so is cheaper than the bug.
    func hasCompleteCachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) async -> Bool
    /// The graph of the region `coordinate` is in where a downloaded area
    /// holds it, read off the device and asking nothing of the network, or
    /// `nil` where none does. What ``assembledGraph(covering:)`` reads a
    /// route's regions from past ``maximumPrefetchRegions``.
    func downloadedGraph(around coordinate: CLLocationCoordinate2D) async -> TrailGraph?
    /// When a download that holds `region` came onto this device, or `nil`
    /// where none does: what a reader that keeps answers worked out over a
    /// region compares, because an area coming down over it or replaced by
    /// another build changes what the region reads as
    /// (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``), and one
    /// going changes nothing the provider reads. Read from the downloads'
    /// directories alone, so it may be asked on every answer — see
    /// ``OverpassTrailLegRouter``.
    func downloadArrival(of region: TrailGraphRegion) -> Date?
}

nonisolated extension TrailGraphProviding {
    /// Highest number of distinct regions one route is allowed to download.
    /// A region is a z12 tile — a few kilometres across — so this covers a
    /// route far longer than a day's walk while keeping a corrupt or
    /// round-the-world track from turning into an unbounded run of Overpass
    /// requests.
    static var maximumPrefetchRegions: Int { 24 }

    /// Highest number of distinct regions one route's graph is assembled
    /// from: the first ``maximumPrefetchRegions`` from wherever they come,
    /// and the rest only where a download holds them, which costs no
    /// request: ten times as many, long enough for a long-distance trail,
    /// and bounded because every region read is held in memory at once.
    static var maximumAssembledRegions: Int { maximumPrefetchRegions * 10 }

    /// None: a provider with no downloads to read. One that has them says so.
    func downloadedGraph(around _: CLLocationCoordinate2D) -> TrailGraph? { nil }

    /// None, for the same provider.
    func downloadArrival(of _: TrailGraphRegion) -> Date? { nil }

    /// Downloads whatever the route crosses that isn't cached yet, then
    /// returns the merged graph.
    ///
    /// Unlike ``cachedGraph(covering:)`` this reaches the network, so it
    /// belongs to explicit, user-initiated work rather than to browsing. A
    /// region that fails is skipped rather than abandoning the rest: a partial
    /// graph still describes most of the route, and the caller reports the
    /// uncovered distance instead of a wrong total. The first failure is only
    /// rethrown when nothing at all could be assembled. A caller that must
    /// tell a region it could not fetch from ground with nothing mapped on it
    /// asks ``assembledGraph(covering:)`` instead.
    func graph(
        covering coordinates: [CLLocationCoordinate2D]
    ) async throws -> TrailGraph? {
        try await assembledGraph(covering: coordinates).graphUnlessNothingCouldBeRead()
    }

    /// What ``graph(covering:)`` assembles, with the first region that could
    /// not be fetched kept beside it rather than dropped, and the regions
    /// missing from it (``AssembledTrailGraph/missingRegions``).
    ///
    /// For the trail maker, which answers a leg the graph cannot join with
    /// *no mapped path here* and keeps that answer: drawn from a graph with a
    /// region missing, it would be an answer about ground nobody looked at.
    /// See ``OverpassTrailLegRouter``. And for a walk's junction warnings,
    /// which read the line again when the missing region could be had
    /// (`JunctionGuide`).
    func assembledGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) async throws -> AssembledTrailGraph {
        var firstFailure: (any Error)?
        var missingRegions: Set<TrailGraphRegion> = []
        let regions = firstCoordinatePerRegion(
            in: coordinates,
            limit: Self.maximumAssembledRegions
        )
        for coordinate in regions.prefix(Self.maximumPrefetchRegions) {
            do {
                try await prefetch(around: coordinate)
            } catch {
                firstFailure = firstFailure ?? error
                if let missing = region(containing: coordinate) { missingRegions.insert(missing) }
            }
        }

        var graph = try await cachedGraph(covering: coordinates)
        // Past the network's budget, a region a download holds is read off
        // the device and merged here rather than kept, so a long route does
        // not push the regions kept for a recording out of the cache. One
        // kept anyway, as a recording through it keeps it, is in the graph
        // already, and missing only once it has expired.
        for coordinate in regions.dropFirst(Self.maximumPrefetchRegions) {
            try Task.checkCancellation()
            guard let downloaded = await downloadedGraph(around: coordinate) else {
                if await !hasCompleteCachedGraph(covering: [coordinate]),
                   let missing = region(containing: coordinate) {
                    missingRegions.insert(missing)
                }
                continue
            }
            graph = graph?.merging(downloaded) ?? downloaded
        }
        return AssembledTrailGraph(graph: graph, failure: firstFailure, missingRegions: missingRegions)
    }

    /// The first coordinate in each distinct region `coordinates` fall in, in
    /// first-seen order and capped at `limit`.
    ///
    /// The first one rather than any one because it is the one a request is
    /// made around, and first-seen order because the cap keeps the start of the
    /// route rather than an arbitrary sample of it. Each coordinate's region is
    /// looked up once, a coordinate outside every region is skipped, and
    /// nothing past the `limit`th region is looked up at all.
    func firstCoordinatePerRegion(
        in coordinates: [CLLocationCoordinate2D],
        limit: Int
    ) -> [CLLocationCoordinate2D] {
        Array(
            coordinates.lazy
                .compactMap { coordinate in
                    region(containing: coordinate).map { (coordinate: coordinate, region: $0) }
                }
                .uniqued(on: \.region)
                .prefix(limit)
                .map(\.coordinate)
        )
    }
}

/// A route's graph as ``TrailGraphProviding/assembledGraph(covering:)``
/// assembled it, and whether a region it crosses could not be fetched.
nonisolated struct AssembledTrailGraph: Sendable {
    /// Every region that could be read, merged, or `nil` when none could.
    let graph: TrailGraph?
    /// The first region fetch that failed, or `nil` when every region the
    /// route crosses was fetched or already cached.
    ///
    /// Beside a graph, it means the graph may lack that region, or hold only
    /// an expired copy of it: what it shows of that ground was not checked.
    let failure: (any Error)?
    /// The regions the route crosses that this assembly could not read
    /// afresh, and a later read could: each one whose fetch failed, which
    /// the graph lacks or holds only an expired copy of, and each one past
    /// ``TrailGraphProviding/maximumPrefetchRegions``, which only a download
    /// is read for, that none holds and the cache holds no current copy of —
    /// not a failure, since nothing was asked.
    /// Past ``TrailGraphProviding/maximumAssembledRegions`` nothing is read,
    /// ever, so none of those is named.
    let missingRegions: Set<TrailGraphRegion>

    /// Whether the graph may lack ground the route crosses that a later read
    /// could add: ``missingRegions``.
    var isPartial: Bool { failure != nil || !missingRegions.isEmpty }

    /// The graph as ``TrailGraphProviding/graph(covering:)`` hands it on:
    /// whatever could be assembled, and the first failure thrown only when
    /// nothing could.
    func graphUnlessNothingCouldBeRead() throws -> TrailGraph? {
        if graph == nil, let failure { throw failure }
        return graph
    }
}

nonisolated enum TrailGraphProviderError: LocalizedError, Equatable, Sendable {
    /// Overpass began the query and gave up on it: a timeout, a memory limit,
    /// or a dispatcher too busy to start. Carries the server's own `remark`,
    /// which names which of those it was.
    ///
    /// Separate from ``server(statusCode:)`` because it does not arrive as
    /// one — see ``OverpassRequest/abort(_:)``, which is where a `200` that is
    /// not an answer is read.
    case aborted(String)
    case invalidResponse
    case malformedGraph(String)
    case rateLimited(retryAfter: TimeInterval)
    case server(statusCode: Int)
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .aborted(let remark): String(localized: "Overpass could not finish the query: \(remark)")
        case .invalidResponse: String(localized: "Overpass returned an invalid response.")
        case .server(let statusCode): String(localized: "Overpass returned HTTP \(statusCode).")
        case .rateLimited: String(localized: "Overpass temporarily rate-limited trail downloads.")
        case .malformedGraph: String(localized: "The downloaded trail graph could not be decoded.")
        case .storage: String(localized: "The trail graph cache could not be updated.")
        }
    }
}

nonisolated struct OverpassHTTPResponse: Sendable {
    let data: Data
    let statusCode: Int
    let headers: [String: String]
}

actor OverpassTrailGraphProvider: TrailGraphProviding {
    typealias Transport = @Sendable (URLRequest) async throws
        -> OverpassHTTPResponse

    /// The grid's own regions, which the squares answer for and
    /// ``TrailGraphCorridor`` walks.
    private static let cacheZoom = TrailGraphSquareGrid.regionZoom
    private static let maximumCacheFiles = 64
    /// How many decoded regions are kept in memory, least recently used
    /// dropped first.
    ///
    /// The disk cap, so the two halves of the cache advertise one bound: a
    /// long session holds at most as many graphs as the directory would, where
    /// it used to hold every region it had ever read. It is also well above
    /// the working set, which is what makes the eviction free on the paths
    /// that matter. A live match reads the one to four regions its twenty-fix
    /// window touches; a recording keeps the three-by-three block around the
    /// hiker downloaded; a route measurement fetches at most
    /// ``TrailGraphProviding/maximumPrefetchRegions``. Even all three at once
    /// leave room, and each live match moves its regions back to the newest
    /// end, so what is taken is a region that a whole cache's worth of others
    /// have been read since. An in-flight fetch holds nothing here until it
    /// lands, and then it lands newest; its waiters are handed the fetch's own
    /// result, so an eviction can never take a graph from under one. Losing an
    /// entry costs a decode from disk while its file lasts, and a download only
    /// once the disk trim has taken that too. So no caller can treat a region
    /// it was once given as kept for good, which is why the recorder asks
    /// again on arriving in one
    /// (``HikeRecorder/prefetchTrailGraphIfNeeded(around:after:)``).
    private static let maximumMemoryRegions = maximumCacheFiles
    /// How long Overpass is allowed to spend on one tile's graph, in seconds.
    ///
    /// Named rather than spelled in the query alone, because the client's own
    /// patience is derived from it — see
    /// ``OverpassRequest/idleTimeout(forServerTimeout:)``. Two numbers that
    /// have to stay in that order should not be two literals in two files.
    nonisolated static let queryTimeoutSeconds = 25
    // The request's shape, its client timeout and the reading of a 429 live in
    // ``OverpassRequest``, which this and ``CuratedTrailSource`` share. See
    // that file for why manners against a volunteer-run API are not a thing to
    // write twice.

    /// What a cached tile holds. Raised whenever that changes, so a tile
    /// written before is treated as expired rather than as current: fetched
    /// again as soon as there is a connection, and still read in the meantime
    /// by a recording that has nothing newer. Format 2 added the roads that
    /// join trails — see ``TrailGraphHighway``.
    nonisolated static let cacheFormat = 2

    private struct CachedGraph: Codable, Sendable {
        let fetchedAt: Date
        let graph: TrailGraph
        /// `nil` in every file written before formats were counted.
        var format: Int?
        /// When the download that held the region as it was asked for came
        /// onto the device: `nil` where none did, and in every file written
        /// before this was kept, which a download holding the region now
        /// has read again once. What ``isCurrent(_:for:)`` dates the copy
        /// by, never `fetchedAt`.
        var downloadArrival: Date?
    }

    /// One shared download, plus the callers currently waiting on it.
    private struct InFlightFetch {
        let id: UUID
        let task: Task<TrailGraph, Error>
        var waiters: Set<UUID>
    }

    /// What a fetch is shared by: its region, and the download that held the
    /// region as it began (``CachedGraph/downloadArrival``). A question asked
    /// once an area holding the region has opened starts a fetch of its own
    /// rather than joining one sent before, whose answer is of the ground
    /// from before — see ``joinFetch(for:startingIfNeeded:)``.
    private struct FetchKey: Hashable {
        let region: TrailGraphRegion
        let arrival: Date?
    }

    private let directory: URL
    private let endpoint: URL
    private let transport: Transport
    private let clock: @Sendable () -> Date
    /// The pre-built squares asked before Overpass, or `nil` for a provider
    /// that asks Overpass alone.
    private let squares: TrailGraphSquareLibrary?
    /// Ordered least to most recently used: a hit moves its region to the
    /// back, and ``remember(_:for:)`` drops from the front past
    /// ``maximumMemoryRegions``.
    private var memory: OrderedDictionary<TrailGraphRegion, CachedGraph> = [:]
    private var inFlight: [FetchKey: InFlightFetch] = [:]
    /// Overpass's `429`, which may be shared with the launch's other
    /// provider — see ``OverpassRetryDeadline``.
    private let retryDeadline: OverpassRetryDeadline
    /// Every caller currently suspended in ``joinFetch(for:startingIfNeeded:)``,
    /// keyed by the same ID as its claim in ``InFlightFetch/waiters``. Kept
    /// apart from `inFlight` because a fetch leaves `inFlight` the moment it
    /// lands, before its waiters have been handed the result.
    private var suspendedWaiters: [UUID: CheckedContinuation<TrailGraph, any Error>] = [:]

    init(
        directory: URL? = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )
        .first?
        .appendingPathComponent("TrailGraphs", isDirectory: true),
        endpoint: URL = OverpassRequest.defaultEndpoint,
        clock: @escaping @Sendable () -> Date = { Date() },
        squares: TrailGraphSquareLibrary? = nil,
        retryDeadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        transport: Transport? = nil
    ) {
        self.directory = directory
            ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenHikes-TrailGraphs", isDirectory: true)
        self.endpoint = endpoint
        self.clock = clock
        self.squares = squares
        self.retryDeadline = retryDeadline
        self.transport = transport ?? OverpassRequest.liveTransport()
    }

    nonisolated func region(
        containing coordinate: CLLocationCoordinate2D
    ) -> TrailGraphRegion? {
        guard Mercator.isRepresentable(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        ) else { return nil }
        return Self.regionKey(for: coordinate)
    }

    func downloadedGraph(around coordinate: CLLocationCoordinate2D) async -> TrailGraph? {
        guard let squares, let key = region(containing: coordinate) else { return nil }
        return await squares.downloadedGraph(for: key)
    }

    nonisolated func downloadArrival(of region: TrailGraphRegion) -> Date? {
        squares?.downloadArrival(of: region)
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) async throws {
        guard let key = region(containing: coordinate) else { return }
        if try cachedGraph(for: key, allowExpired: false) != nil { return }
        try Task.checkCancellation()
        _ = try await joinFetch(for: fetchKey(for: key), startingIfNeeded: true)
    }

    /// `region`, with the download that holds it now, read before anything
    /// is asked about it.
    private func fetchKey(for region: TrailGraphRegion) -> FetchKey {
        FetchKey(region: region, arrival: squares?.downloadArrival(of: region))
    }

    // MARK: In-flight fetches

    /// Awaits the fetch for `key`, starting one if nobody else has.
    ///
    /// The caller is registered as a waiter for as long as it is suspended
    /// here, and the fetch is cancelled the moment its *last* waiter goes
    /// away. That is what makes `cancelTrailGraphPrefetches()` actually stop
    /// the radio: an unstructured `Task` does not inherit cancellation, so
    /// awaiting `task.value` alone left the request — and the file write and
    /// cache trim behind it — running after the user stopped recording.
    ///
    /// Reference counted rather than cancelled outright because `inFlight`
    /// exists to deduplicate: a live recording and a route measurement can be
    /// waiting on the same region, and one giving up must not cancel the
    /// other's download.
    ///
    /// Shared only over the same download (``FetchKey``): a request sent
    /// before an area holding the region opened answers for the ground from
    /// before it, and a caller that read the area's arrival would keep that
    /// answer under the area's.
    private func joinFetch(
        for key: FetchKey,
        startingIfNeeded: Bool
    ) async throws -> TrailGraph? {
        let fetch: InFlightFetch
        if let existing = inFlight[key] {
            fetch = existing
        } else {
            guard startingIfNeeded else { return nil }
            // Overpass's refusal is Overpass's: a provider with squares may
            // still have them answer, and asks before it would ask Overpass.
            if squares == nil, let delay = retryDeadline.delay(at: clock()) {
                throw TrailGraphProviderError.rateLimited(retryAfter: delay)
            }
            fetch = beginFetch(for: key)
        }

        let waiterID = UUID()
        inFlight[key]?.waiters.insert(waiterID)
        // Idempotent by construction — `waiters` is a set keyed on this
        // caller — so the cancellation handler and this `defer` can both fire
        // without double-releasing somebody else's claim.
        defer { releaseWaiter(waiterID, from: key, fetchID: fetch.id) }

        // Each caller suspends on its own continuation rather than on
        // `task.value`, because only then can giving up end *this* wait while
        // the download goes on for whoever still wants it. Awaiting the task
        // directly could not: dropping the claim cancels nothing while another
        // waiter remains, so the caller who gave up stayed suspended until the
        // other caller's download finished — and Stop, which races its
        // prefetches against a budget in a task group that waits for its
        // cancelled children, waited with it. The continuation is resumed
        // exactly once, by whichever comes first: the fetch's outcome or this
        // caller's cancellation (``resumeWaiter(_:with:)``).
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                suspendedWaiters[waiterID] = continuation
                // Inherits the actor, so the hand-back is a plain call. A
                // waiter that has already left is no longer in
                // `suspendedWaiters`, which makes this a no-op for it.
                Task {
                    let outcome = await fetch.task.result
                    self.resumeWaiter(waiterID, with: outcome)
                }
            }
        } onCancel: {
            // Runs synchronously wherever cancellation happened, so it cannot
            // touch actor state and hops instead. That hop is what keeps the
            // order safe: `abandonWait` needs this actor, and the caller does
            // not give it up until it has stored its continuation and
            // suspended, so a cancellation that lands anywhere before the store
            // still finds the continuation to resume. The `Task.isCancelled`
            // check above is only a shortcut for a caller that arrives already
            // cancelled.
            Task { await self.abandonWait(waiterID, from: key, fetchID: fetch.id) }
        }
    }

    /// Ends one caller's wait with `outcome`, if it is still waiting.
    private func resumeWaiter(
        _ waiterID: UUID,
        with outcome: Result<TrailGraph, any Error>
    ) {
        suspendedWaiters.removeValue(forKey: waiterID)?.resume(with: outcome)
    }

    /// One caller giving up: its own wait ends now, and its claim on the
    /// download goes, which cancels the download only if it was the last.
    private func abandonWait(
        _ waiterID: UUID,
        from key: FetchKey,
        fetchID: UUID
    ) {
        resumeWaiter(waiterID, with: .failure(CancellationError()))
        releaseWaiter(waiterID, from: key, fetchID: fetchID)
    }

    private func beginFetch(for key: FetchKey) -> InFlightFetch {
        let fetchID = UUID()
        let capturedEndpoint = endpoint
        let capturedTransport = transport
        let capturedSquares = squares
        let task = Task { [weak self] () throws -> TrailGraph in
            do {
                let region = try await Self.fetchRegion(
                    key.region,
                    squares: capturedSquares,
                    refusal: { [weak self] in await self?.overpassRefusalDelay() },
                    refused: { [weak self] delay in await self?.recordOverpassRefusal(delay) ?? delay },
                    endpoint: capturedEndpoint,
                    transport: capturedTransport
                )
                try Task.checkCancellation()
                try await self?.finishFetch(of: region, for: key, fetchID: fetchID)
                return region.graph
            } catch {
                // A `429` is recorded where Overpass sent it, in
                // `fetchRegion`, never here: a fetch fails as rate-limited
                // too when the deadline refused it before Overpass was asked,
                // and recording that again would push the shared deadline
                // back by the time the refusal took to arrive.
                await self?.clearFetch(key, fetchID: fetchID)
                throw error
            }
        }
        let fetch = InFlightFetch(id: fetchID, task: task, waiters: [])
        inFlight[key] = fetch
        return fetch
    }

    /// Caching lives in the task rather than in the awaiting path, so a region
    /// downloaded for a caller that has since gone away is still recorded once
    /// — and once only, however many waiters there were.
    ///
    /// - Parameter region: The region's graph, and when what it was read
    ///   from was fetched, for a region read out of a square fetched before
    ///   it, which expires with the square — see ``TrailGraphSquareLibrary``.
    ///   `nil` for one Overpass has just answered.
    /// - Parameter key: The region, and the download that held it as the
    ///   fetch began, read then — see ``CachedGraph/downloadArrival``. A copy
    ///   a download already supersedes as it lands is not kept, or one sent
    ///   before an area opened could land after the area's own read and take
    ///   its place.
    private func finishFetch(
        of region: (graph: TrailGraph, fetchedAt: Date?),
        for key: FetchKey,
        fetchID: UUID
    ) throws {
        clearFetch(key, fetchID: fetchID)
        guard squares?.downloadSupersedes(key.region, readOver: key.arrival) != true else { return }
        var cached = CachedGraph(fetchedAt: region.fetchedAt ?? clock(), graph: region.graph, format: Self.cacheFormat)
        cached.downloadArrival = key.arrival
        remember(cached, for: key.region)
        try write(cached, for: key.region)
        OverpassCache.trim(directory, keeping: Self.maximumCacheFiles, at: clock())
    }

    private func clearFetch(_ key: FetchKey, fetchID: UUID) {
        guard inFlight[key]?.id == fetchID else { return }
        inFlight[key] = nil
    }

    private func releaseWaiter(
        _ waiterID: UUID,
        from key: FetchKey,
        fetchID: UUID
    ) {
        guard var fetch = inFlight[key], fetch.id == fetchID else { return }
        fetch.waiters.remove(waiterID)
        guard fetch.waiters.isEmpty else {
            inFlight[key] = fetch
            return
        }
        inFlight[key] = nil
        fetch.task.cancel()
    }

    func cachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) async throws -> TrailGraph? {
        let keys = Set(coordinates.compactMap(region(containing:)))
        guard !keys.isEmpty else { return nil }

        var combined: TrailGraph?
        for key in keys {
            let resolvedGraph: TrailGraph?
            if let cached = try cachedGraph(
                for: key,
                allowExpired: false
            ) {
                resolvedGraph = cached.graph
            } else if case let fetching = fetchKey(for: key), inFlight[fetching] != nil {
                do {
                    // Joins as a waiter rather than awaiting the task
                    // directly: a measurement reading the cache and a
                    // recording prefetching the same region share one
                    // download, and the recording stopping must not cancel it
                    // out from under the measurement.
                    resolvedGraph = try await joinFetch(
                        for: fetching,
                        startingIfNeeded: false
                    )
                } catch {
                    if let expired = try cachedGraph(
                        for: key,
                        allowExpired: true
                    ) {
                        resolvedGraph = expired.graph
                    } else {
                        throw error
                    }
                }
            } else if let expired = try cachedGraph(
                for: key,
                allowExpired: true
            ) {
                resolvedGraph = expired.graph
            } else {
                resolvedGraph = nil
            }

            if let resolvedGraph {
                combined = combined?.merging(resolvedGraph) ?? resolvedGraph
            }
        }
        return combined
    }

    /// Complete when every distinct region the route crosses has an unexpired
    /// entry. Expired entries deliberately don't count: ``cachedGraph(covering:)``
    /// falls back to them so a live recording is never left without a graph,
    /// but a measurement should refetch rather than quietly report month-old
    /// tagging.
    func hasCompleteCachedGraph(
        covering coordinates: [CLLocationCoordinate2D]
    ) -> Bool {
        let keys = Set(coordinates.compactMap(region(containing:)))
        guard !keys.isEmpty else { return false }
        return keys.allSatisfy { key in
            (try? cachedGraph(for: key, allowExpired: false)) != nil
        }
    }

    private func cachedGraph(
        for key: TrailGraphRegion,
        allowExpired: Bool
    ) throws -> CachedGraph? {
        if let cached = memory[key] {
            guard allowExpired || isCurrent(cached, for: key) else { return nil }
            touch(key)
            return cached
        }

        let url = fileURL(for: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let cached = try JSONDecoder().decode(
                CachedGraph.self,
                from: Data(contentsOf: url)
            )
            guard allowExpired || isCurrent(cached, for: key) else { return nil }
            remember(cached, for: key)
            return cached
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw TrailGraphProviderError.storage(error.localizedDescription)
        }
    }

    /// Keeps `cached` as the most recently used region, dropping the least
    /// recently used past ``maximumMemoryRegions``.
    ///
    /// Assigned where it stands and *then* moved, as
    /// ``CuratedTrailSource`` does: a refetch replaces an entry the subscript
    /// would otherwise leave at its old place in the order.
    private func remember(_ cached: CachedGraph, for key: TrailGraphRegion) {
        memory[key] = cached
        touch(key)
        if memory.count > Self.maximumMemoryRegions {
            memory.removeFirst(memory.count - Self.maximumMemoryRegions)
        }
    }

    /// Moves `key` to the newest end of the eviction order.
    private func touch(_ key: TrailGraphRegion) {
        guard memory[key] != nil else { return }
        memory.move(keys: CollectionOfOne(key), to: memory.count)
    }

    /// Whether `cached` is `key`'s graph as it stands: of this format,
    /// younger than ``OverpassCache/lifetime``, and not asked for before a
    /// download that holds the region came onto the device. One asked for
    /// before, a request still out as the download opened included, is read
    /// again out of the download, and stands meanwhile as an expired copy
    /// does (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``).
    private func isCurrent(_ cached: CachedGraph, for key: TrailGraphRegion) -> Bool {
        cached.format == Self.cacheFormat
            && clock().timeIntervalSince(cached.fetchedAt) <= OverpassCache.lifetime
            && squares?.downloadSupersedes(key, readOver: cached.downloadArrival) != true
    }

    private func write(
        _ cached: CachedGraph,
        for key: TrailGraphRegion
    ) throws {
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            Self.excludeFromBackup(directory)
            try JSONEncoder().encode(cached).write(
                to: fileURL(for: key),
                options: .atomic
            )
        } catch {
            throw TrailGraphProviderError.storage(error.localizedDescription)
        }
    }

    private func fileURL(for key: TrailGraphRegion) -> URL {
        directory.appendingPathComponent(
            "\(key.zoom)-\(key.x)-\(key.y).\(OverpassCache.fileExtension)"
        )
    }
}

extension OverpassTrailGraphProvider {
    /// How many callers are currently waiting on the downloads for
    /// `region`: the one sent before an area holding it opened and the one
    /// sent since, where both are out.
    ///
    /// A test seam, like the injectable transport and clock above: the
    /// reference counting is the whole reason one caller's cancellation does
    /// not stop another's download, and it is otherwise unobservable. Nothing
    /// in the app reads it.
    func waiterCount(for region: TrailGraphRegion) -> Int {
        inFlight.reduce(0) { count, fetch in count + (fetch.key.region == region ? fetch.value.waiters.count : 0) }
    }

    /// Where the provider for everything but the trail maker keeps its
    /// regions: apart from the maker's, because builds before this one filled
    /// it from the public database's squares, whose regions hold no roads,
    /// and the maker's own directory has to go on holding what it routes
    /// over.
    static func trailsDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("TrailGraphTrails", isDirectory: true)
    }

    /// How long Overpass has asked to be left alone, or `nil` when it has
    /// not — checked before Overpass is asked by a provider with squares,
    /// which ``joinFetch(for:startingIfNeeded:)`` lets past it.
    func overpassRefusalDelay() -> TimeInterval? {
        retryDeadline.delay(at: clock())
    }

    /// Overpass itself answered `429`: records it on the shared deadline and
    /// says how long is left to wait, which an earlier refusal may make
    /// longer than `delay`.
    func recordOverpassRefusal(_ delay: TimeInterval) -> TimeInterval {
        retryDeadline.refuse(for: delay, at: clock())
    }

    /// A region's graph: from the squares when they answer, with when their
    /// square was fetched, and otherwise from Overpass, unless Overpass has
    /// asked to be left alone.
    ///
    /// - Parameters:
    ///   - refusal: how long Overpass has asked to be left alone, read before
    ///     it is asked.
    ///   - refused: records a `429` Overpass sent and answers how long is left
    ///     to wait. Only that `429` reaches it, never the refusal above.
    nonisolated static func fetchRegion(
        _ key: TrailGraphRegion,
        squares: TrailGraphSquareLibrary?,
        refusal: @Sendable () async -> TimeInterval?,
        refused: @Sendable (TimeInterval) async -> TimeInterval,
        endpoint: URL,
        transport: Transport
    ) async throws -> (graph: TrailGraph, fetchedAt: Date?) {
        try Task.checkCancellation()
        if case let .graph(prebuilt, fetchedAt) = await squares?.graph(for: key) ?? .uncovered {
            return (prebuilt, fetchedAt)
        }
        // A region given up on while the squares were asked would otherwise
        // go on to ask Overpass for nobody.
        try Task.checkCancellation()
        if let delay = await refusal() {
            throw TrailGraphProviderError.rateLimited(retryAfter: delay)
        }
        do {
            return (try await fetchGraph(for: key, endpoint: endpoint, transport: transport), nil)
        } catch TrailGraphProviderError.rateLimited(let delay) {
            throw TrailGraphProviderError.rateLimited(retryAfter: await refused(delay))
        }
    }
}

private extension OverpassTrailGraphProvider {
    /// Leaves `directory` out of the device's backups: a region is
    /// downloaded again whenever it is missing, so it spends none of the
    /// hiker's iCloud backup, as the tile cache spends none. Asked on every
    /// write, because a write is what makes the directory, and best effort.
    nonisolated static func excludeFromBackup(_ directory: URL) {
        var excluded = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
    }

    nonisolated static func regionKey(
        for coordinate: CLLocationCoordinate2D
    ) -> TrailGraphRegion {
        TrailGraphRegion(containing: coordinate, zoom: cacheZoom)
    }

    nonisolated static func fetchGraph(
        for key: TrailGraphRegion,
        endpoint: URL,
        transport: Transport
    ) async throws -> TrailGraph {
        // The squares read a region out of a square by the same box.
        let request = OverpassRequest.post(
            query(for: TrailGraphSquareLibrary.bounds(of: key)),
            to: endpoint,
            awaiting: queryTimeoutSeconds
        )
        let response = try await transport(request)
        return try decodeGraph(from: OverpassRequest.body(of: response))
    }

    nonisolated private static func query(for box: TrailGraphSquareLibrary.Bounds) -> String {
        let bounds = "\(box.south),\(box.west),\(box.north),\(box.east)"
        return """
        [out:json][timeout:\(queryTimeoutSeconds)];
        way["highway"~"^(\(TrailGraphHighway.all.joined(separator: "|")))$"](\(bounds))->.ways;
        rel(bw.ways)["route"="hiking"]->.routes;
        node(w.ways)->.wayNodes;
        (.ways;.routes;.wayNodes;);
        out body;
        """
    }
}
