//
//  OverpassTrailGraphProvider.swift
//  OpenHikes
//
//  Bounded OSM trail-graph prefetch and durable cache. Only the map region is
//  sent to Overpass; the recorded trace never leaves the device.
//
//  A provider handed the trail graph's squares asks them first, and Overpass
//  only for a region they cannot answer: see ``TrailGraphSquareLibrary`` and
//  `OpenHikesModel.makeTrailGraphProviders(retryDeadline:)`.

import Algorithms
import CoreLocation
import Foundation
import OpenHikesShared
import OrderedCollections
import Synchronization

nonisolated struct TrailGraphRegion: Codable, Hashable, Sendable {
    let zoom: Int
    let x: Int
    let y: Int
}

nonisolated extension TrailGraphRegion {
    /// The slippy-map tile at `zoom` that `coordinate` is in, its column
    /// wrapped onto the map and its row clamped to it. The provider's keys and
    /// ``TrailGraphCorridor``'s walk both use it, so that they agree about
    /// which region a leg's end is in.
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
    /// Whether the region `coordinate` is in is kept, and current.
    ///
    /// ``assembledGraph(covering:)`` asks this of each region past the ones it
    /// may ask the network for: a region that is not kept is read out of a
    /// downloaded area that holds it, or named missing.
    /// ``cachedGraph(covering:)`` merges whatever is on disk, and cannot tell a
    /// region nobody fetched from one with nothing mapped in it.
    ///
    /// No default implementation, because "kept whenever
    /// `cachedGraph(covering:)` answers" is quietly wrong for a provider that
    /// keeps regions.
    func isKept(around coordinate: CLLocationCoordinate2D) async -> Bool
    /// The graph of the region `coordinate` is in where a downloaded area
    /// holds it, asking nothing of the network, or `nil` where none does.
    func downloadedGraph(around coordinate: CLLocationCoordinate2D) async -> TrailGraph?
    /// When a download that holds `region` came onto this device, or `nil`
    /// where none does, for a reader that keeps answers worked out over a
    /// region: see
    /// ``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``. Cheap
    /// enough to ask on every answer.
    func downloadArrival(of region: TrailGraphRegion) -> Date?
    /// Names the regions the recording under way has walked in, until the next
    /// call names others. The newest few stay in memory whatever else is read,
    /// for live matching. Synchronous, so that the region a fix arrives in is
    /// held before anything is read for it.
    func holdForRecording(_ regions: Set<TrailGraphRegion>)
    /// Lets go of every region in memory but the newest few of a recording.
    /// Each is read from disk again when it is next asked for.
    func releaseMemory() async
}

nonisolated extension TrailGraphProviding {
    /// Highest number of distinct regions, a few kilometres across each, that
    /// one route may download. Far longer than a day's walk, and a stop on a
    /// corrupt or round-the-world track.
    static var maximumPrefetchRegions: Int { 24 }

    /// Highest number of distinct regions one route's graph is assembled from:
    /// past ``maximumPrefetchRegions`` only those a download holds, which cost
    /// no request. Bounded because every region read is held in memory at
    /// once.
    static var maximumAssembledRegions: Int { maximumPrefetchRegions * 10 }

    /// None, for a provider with no downloads to read.
    func downloadedGraph(around _: CLLocationCoordinate2D) -> TrailGraph? { nil }

    /// None, for the same provider.
    func downloadArrival(of _: TrailGraphRegion) -> Date? { nil }

    /// Nothing, for a provider whose regions never leave memory.
    func holdForRecording(_: Set<TrailGraphRegion>) {
        // It lets go of none.
    }

    /// Nothing, for the same provider.
    func releaseMemory() {
        // It has none to let go of.
    }

    /// Downloads whatever the route crosses that isn't cached yet, then
    /// returns the merged graph. For explicit, user-initiated work, because it
    /// reaches the network.
    ///
    /// A region that fails is skipped, and the first failure is thrown only
    /// when nothing at all could be read. A caller that must tell a region it
    /// could not fetch from ground with nothing mapped on it asks
    /// ``assembledGraph(covering:)``.
    func graph(
        covering coordinates: [CLLocationCoordinate2D]
    ) async throws -> TrailGraph? {
        try await assembledGraph(covering: coordinates).graphUnlessNothingCouldBeRead()
    }

    /// What ``graph(covering:)`` assembles, with the first failure and the
    /// missing regions kept beside it.
    ///
    /// ``OverpassTrailLegRouter`` keeps *no mapped path here* as an answer,
    /// and from a graph with a region missing that would be about ground
    /// nobody looked at. `JunctionGuide` reads its line again when a missing
    /// region can be had.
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

        // Past the network's budget a downloaded region is merged here and not
        // kept, so that a long route does not push a recording's regions out
        // of the cache. One kept anyway is in the cached graph, and no
        // download is read over it: where the area it came from is gone,
        // another may hold an earlier build. Asked before the cache is read,
        // or a region that lands in between is in neither.
        var unkept: [CLLocationCoordinate2D] = []
        for coordinate in regions.dropFirst(Self.maximumPrefetchRegions)
            where await !isKept(around: coordinate) {
            unkept.append(coordinate)
        }

        var graphs: [TrailGraph] = []
        if let cached = try await cachedGraph(covering: coordinates) { graphs.append(cached) }
        for coordinate in unkept {
            try Task.checkCancellation()
            guard let downloaded = await downloadedGraph(around: coordinate) else {
                if await !isKept(around: coordinate),
                   let missing = region(containing: coordinate) {
                    missingRegions.insert(missing)
                }
                continue
            }
            graphs.append(downloaded)
        }
        return AssembledTrailGraph(
            graph: TrailGraph.merged(graphs),
            failure: firstFailure,
            missingRegions: missingRegions
        )
    }

    /// The first coordinate in each distinct region `coordinates` fall in, in
    /// first-seen order and capped at `limit`, so that the cap keeps the start
    /// of the route. Nothing past the `limit`th region is looked up.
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

nonisolated enum TrailGraphProviderError: LogOnlyError, Equatable, Sendable {
    /// Overpass began the query and gave up on it, with its own `remark`. It
    /// arrives as a `200`: see ``OverpassRequest/abort(_:)``.
    case aborted(String)
    case invalidResponse
    case malformedGraph(String)
    case rateLimited(retryAfter: TimeInterval)
    case server(statusCode: Int)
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
    /// The same bound as the disk's. A region dropped here is decoded from
    /// disk again, so no caller may treat a region it was given as kept: see
    /// ``HikeRecorder/prefetchTrailGraphIfNeeded(around:after:)``.
    private static let maximumMemoryRegions = maximumCacheFiles
    /// How many edges the regions in memory may have between them. One is 200
    /// to 400 bytes of heap with its share of the nodes and names, measured on
    /// a Mac, so this is 50 to 100 MB: some 16 regions of a well-mapped valley
    /// at 15,000 edges each, where a day's walk crosses fewer than ten.
    static let maximumMemoryEdges = 250_000
    /// The newest regions kept however many edges they have: as many as meet
    /// at a corner, or a line round one in a city would be read from disk
    /// again at every ask.
    private static let minimumMemoryRegions = 4
    /// How long Overpass may spend on one tile's graph, in seconds. The
    /// client's own patience is derived from it: see
    /// ``OverpassRequest/idleTimeout(forServerTimeout:)``.
    nonisolated static let queryTimeoutSeconds = 25

    /// What a cached tile holds, raised whenever that changes: a tile in
    /// another format reads as expired, fetched again and still used
    /// meanwhile. Format 2 added the roads that join trails. How its file is
    /// packed is counted apart (``CachedTrailGraph/formatVersion``).
    nonisolated static let cacheFormat = 2

    /// One shared download, plus the callers currently waiting on it.
    private struct InFlightFetch {
        let id: UUID
        let task: Task<TrailGraph, Error>
        var waiters: Set<UUID>
    }

    /// What a fetch is shared by: its region, and the download that held the
    /// region as it began. A question asked after an area opened must not join
    /// a fetch sent before, whose answer it would keep under the area's
    /// arrival.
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
    /// Ordered least to most recently used, for ``remember(_:for:)``.
    private var memory: OrderedDictionary<TrailGraphRegion, CachedTrailGraph> = [:]
    /// The regions whose last write failed, so that disk has no copy, or an
    /// older one.
    private var unfiled: Set<TrailGraphRegion> = []
    /// The files being read, for a second caller to wait on.
    private var readings: [TrailGraphRegion: Task<CachedTrailGraph?, Never>] = [:]
    /// See ``holdForRecording(_:)``.
    private let recordingRegions = Mutex<Set<TrailGraphRegion>>([])
    private var inFlight: [FetchKey: InFlightFetch] = [:]
    /// Overpass's `429`, shared with every other caller in the launch.
    private let retryDeadline: OverpassRetryDeadline
    private let maximumMemoryEdges: Int
    /// Every caller suspended in ``joinFetch(for:startingIfNeeded:)``, keyed
    /// by its claim in ``InFlightFetch/waiters``. Apart from `inFlight`, which
    /// a fetch leaves before its waiters have been handed the result.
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
        maximumMemoryEdges: Int = OverpassTrailGraphProvider.maximumMemoryEdges,
        transport: Transport? = nil
    ) {
        self.directory = directory
            ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenHikes-TrailGraphs", isDirectory: true)
        self.endpoint = endpoint
        self.clock = clock
        self.squares = squares
        self.retryDeadline = retryDeadline
        self.maximumMemoryEdges = maximumMemoryEdges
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
        if await cachedGraph(for: key, allowExpired: false) != nil { return }
        try Task.checkCancellation()
        _ = try await joinFetch(for: fetchKey(for: key), startingIfNeeded: true)
    }

    /// `region`, with the download that holds it now, read before anything is
    /// asked about it.
    private func fetchKey(for region: TrailGraphRegion) -> FetchKey {
        FetchKey(region: region, arrival: squares?.downloadArrival(of: region))
    }

    // MARK: In-flight fetches

    /// Awaits the fetch for `key`, starting one if nobody else has.
    ///
    /// The fetch is cancelled the moment its last waiter goes away, which is
    /// what lets `cancelTrailGraphPrefetches()` stop the radio: an
    /// unstructured `Task` does not inherit cancellation. Never sooner,
    /// because a recording and a route measurement can be waiting on the same
    /// region, and one giving up must not cancel the other's download.
    private func joinFetch(
        for key: FetchKey,
        startingIfNeeded: Bool
    ) async throws -> TrailGraph? {
        let fetch: InFlightFetch
        if let existing = inFlight[key] {
            fetch = existing
        } else {
            guard startingIfNeeded else { return nil }
            // Overpass's refusal does not stop the squares, which may still
            // answer.
            if squares == nil, let delay = retryDeadline.delay(at: clock()) {
                throw TrailGraphProviderError.rateLimited(retryAfter: delay)
            }
            fetch = beginFetch(for: key)
        }

        let waiterID = UUID()
        inFlight[key]?.waiters.insert(waiterID)
        // Idempotent, so the cancellation handler and this `defer` can both
        // fire.
        defer { releaseWaiter(waiterID, from: key, fetchID: fetch.id) }

        // Each caller suspends on its own continuation and not on
        // `task.value`, so that giving up ends this wait while the download
        // goes on for another waiter. Otherwise Stop, whose task group waits
        // for its cancelled children, would wait for somebody else's download.
        // Resumed exactly once: ``resumeWaiter(_:with:)``.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                suspendedWaiters[waiterID] = continuation
                // Inherits the actor, so the hand-back is a plain call, and a
                // no-op for a waiter that has already left.
                Task {
                    let outcome = await fetch.task.result
                    self.resumeWaiter(waiterID, with: outcome)
                }
            }
        } onCancel: {
            // Runs wherever cancellation happened, so it hops to the actor.
            // The caller does not give the actor up before its continuation is
            // stored, so `abandonWait` always finds it.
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
        let capturedDeadline = retryDeadline
        let capturedClock = clock
        let task = Task { [weak self] () throws -> TrailGraph in
            do {
                let graph = try await Self.fetchRegion(
                    key.region,
                    squares: capturedSquares,
                    retryDeadline: capturedDeadline,
                    clock: capturedClock,
                    endpoint: capturedEndpoint,
                    transport: capturedTransport
                )
                try Task.checkCancellation()
                await self?.finishFetch(with: graph, for: key, fetchID: fetchID)
                return graph
            } catch {
                // A `429` is recorded where Overpass sent it, in
                // `fetchRegion`, never here: a fetch the deadline refused
                // fails as rate-limited too, and recording that would push the
                // shared deadline back.
                await self?.clearFetch(key, fetchID: fetchID)
                throw error
            }
        }
        let fetch = InFlightFetch(id: fetchID, task: task, waiters: [])
        inFlight[key] = fetch
        return fetch
    }

    /// Cached in the task and not in the awaiting path, so that a region is
    /// recorded once, however many waiters there were and whether or not they
    /// are still there.
    ///
    /// A copy a download already supersedes as it lands is not kept, or it
    /// could take the place of the area's own read.
    private func finishFetch(
        with graph: TrailGraph,
        for key: FetchKey,
        fetchID: UUID
    ) {
        clearFetch(key, fetchID: fetchID)
        guard squares?.downloadSupersedes(key.region, readOver: key.arrival) != true else { return }
        var cached = CachedTrailGraph(fetchedAt: clock(), graph: graph, format: Self.cacheFormat)
        cached.downloadArrival = key.arrival
        write(cached, for: key.region)
        remember(cached, for: key.region)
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
        var graphs: [TrailGraph] = []
        // Those in memory first, or reading the others would let go of them,
        // and each would be read from disk in its turn.
        let (absent, held) = Set(coordinates.compactMap(region(containing:)))
            .partitioned { memory[$0] != nil }
        for key in held + absent {
            if let graph = try await heldGraph(for: key) { graphs.append(graph) }
        }
        return graphs.count > 1 ? await Self.merged(graphs) : graphs.first
    }

    /// Off the actor, for the reason ``storedGraph(for:)`` reads off it.
    @concurrent
    nonisolated private static func merged(_ graphs: [TrailGraph]) async -> TrailGraph? {
        TrailGraph.merged(graphs)
    }

    /// `key`'s current copy, else the one on its way, else an expired one. A
    /// fetch that fails is thrown only where there is no expired copy.
    private func heldGraph(for key: TrailGraphRegion) async throws -> TrailGraph? {
        if let current = await cachedGraph(for: key, allowExpired: false) { return current.graph }
        do {
            // Joins as a waiter, so that a recording that stops does not
            // cancel the download under a measurement reading the same region.
            if let landed = try await joinFetch(for: fetchKey(for: key), startingIfNeeded: false) {
                return landed
            }
        } catch {
            guard let expired = await cachedGraph(for: key, allowExpired: true) else { throw error }
            return expired.graph
        }
        return await cachedGraph(for: key, allowExpired: true)?.graph
    }

    /// An expired copy doesn't count, though ``cachedGraph(covering:)`` falls
    /// back to it: ``assembledGraph(covering:)`` then looks for a newer one in
    /// a downloaded area.
    func isKept(around coordinate: CLLocationCoordinate2D) async -> Bool {
        guard let key = region(containing: coordinate) else { return false }
        return await cachedGraph(for: key, allowExpired: false) != nil
    }
}

// MARK: - The regions in memory and on disk

extension OverpassTrailGraphProvider {
    /// The region kept in memory or on disk, or `nil`.
    private func cachedGraph(for key: TrailGraphRegion, allowExpired: Bool) async -> CachedTrailGraph? {
        guard let cached = await storedGraph(for: key),
              allowExpired || isCurrent(cached, for: key) else { return nil }
        touch(key)
        return cached
    }

    /// `key`'s copy, whatever its age. Read off the actor, because a line can
    /// need two dozen files, and live matching would wait behind them all.
    private func storedGraph(for key: TrailGraphRegion) async -> CachedTrailGraph? {
        if let held = memory[key] { return held }
        let reading = readings[key] ?? beginReading(key)
        let stored = await reading.value
        // A fetch that landed meanwhile is newer than the file.
        return memory[key] ?? stored
    }

    /// One file at a time, behind those already being read, so that what
    /// decoding takes beside the graphs themselves is never taken twice over.
    private func beginReading(_ key: TrailGraphRegion) -> Task<CachedTrailGraph?, Never> {
        let url = fileURL(for: key)
        let reading = Task { [ahead = Array(readings.values)] () -> CachedTrailGraph? in
            for earlier in ahead { _ = await earlier.value }
            let file = await Self.decodeFile(at: url)
            readings[key] = nil
            guard let file else { return nil }
            if memory[key] == nil {
                // An earlier build's JSON is decoded once, and read packed
                // from then on.
                if !file.isPacked { write(file.cached, for: key) }
                remember(file.cached, for: key)
            }
            return file.cached
        }
        readings[key] = reading
        return reading
    }

    /// A file that will not decode is a miss, and is deleted.
    @concurrent
    nonisolated private static func decodeFile(at url: URL) async -> (cached: CachedTrailGraph, isPacked: Bool)? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        guard let cached = try? CachedTrailGraph(decoding: data) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return (cached, CachedTrailGraph.isPacked(data))
    }

    /// Keeps `cached` as the most recently used region, and lets go of the
    /// least recently used past the bounds. Assigned and then moved, because
    /// the subscript leaves a replaced entry at its old place in the order.
    private func remember(_ cached: CachedTrailGraph, for key: TrailGraphRegion) {
        memory[key] = cached
        touch(key)
        var edges = memory.values.reduce(0) { $0 + $1.graph.edges.count }
        for old in releasableRegions().dropLast(Self.minimumMemoryRegions)
            where edges > maximumMemoryEdges || memory.count > Self.maximumMemoryRegions {
            let count = memory[old]?.graph.edges.count ?? 0
            if letGo(of: old) { edges -= count }
        }
        // The count bounds what the disk refuses too.
        if memory.count > Self.maximumMemoryRegions {
            memory.removeFirst(memory.count - Self.maximumMemoryRegions)
        }
    }

    /// The regions in memory but the newest few of a recording, least recently
    /// used first. Not all it walked in: a long ride's would be held in the
    /// background through every memory warning, and only Stop reads them again.
    private func releasableRegions() -> [TrailGraphRegion] {
        let walked = recordingRegions.withLock(\.self)
        let held = memory.keys.filter(walked.contains).suffix(Self.minimumMemoryRegions)
        return memory.keys.filter { !held.contains($0) }
    }

    nonisolated func holdForRecording(_ regions: Set<TrailGraphRegion>) {
        recordingRegions.withLock { $0 = regions }
    }

    func releaseMemory() {
        for key in releasableRegions() { letGo(of: key) }
    }

    /// Takes `key` out of memory, unless disk has no copy of it and will not
    /// take one: the next ask would download it again. Its file is stamped as
    /// used now, or the trim would delete it by the day it was written.
    @discardableResult private func letGo(of key: TrailGraphRegion) -> Bool {
        guard let cached = memory[key] else { return false }
        let isFiled = !unfiled.contains(key) && (try? FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: fileURL(for: key).path
        )) != nil
        guard isFiled || write(cached, for: key) else { return false }
        memory[key] = nil
        return true
    }

    /// Moves `key` to the newest end of the eviction order.
    private func touch(_ key: TrailGraphRegion) {
        guard memory[key] != nil else { return }
        memory.move(keys: CollectionOfOne(key), to: memory.count)
    }

    /// Whether `cached` is `key`'s graph as it stands: of this format, younger
    /// than ``OverpassCache/lifetime``, and not superseded by a download
    /// (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``).
    private func isCurrent(_ cached: CachedTrailGraph, for key: TrailGraphRegion) -> Bool {
        cached.format == Self.cacheFormat
            && clock().timeIntervalSince(cached.fetchedAt) <= OverpassCache.lifetime
            && squares?.downloadSupersedes(key, readOver: cached.downloadArrival) != true
    }

    /// Best effort: the caller already has the graph, so a write that fails
    /// must not fail the fetch. Answers whether the file was written.
    @discardableResult private func write(_ cached: CachedTrailGraph, for key: TrailGraphRegion) -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // On every write, because a write is what makes the directory.
        try? directory.excludeFromBackup()
        do {
            try cached.encoded().write(to: fileURL(for: key), options: .atomic)
            unfiled.remove(key)
            return true
        } catch {
            unfiled.insert(key)
            return false
        }
    }

    /// Named as every file of these caches is, though it holds no JSON: a
    /// region fetched again takes the place of the JSON an earlier build left,
    /// and ``OverpassCache/trim(_:keeping:at:droppingUnusedSince:)`` counts it.
    private func fileURL(for key: TrailGraphRegion) -> URL {
        directory.appendingPathComponent(
            "\(key.zoom)-\(key.x)-\(key.y).\(OverpassCache.fileExtension)"
        )
    }
}

extension OverpassTrailGraphProvider {
    /// How many callers are waiting on the downloads for `region`. A test
    /// seam: that one caller's cancellation does not stop another's download
    /// is otherwise unobservable.
    func waiterCount(for region: TrailGraphRegion) -> Int {
        inFlight.reduce(0) { count, fetch in count + (fetch.key.region == region ? fetch.value.waiters.count : 0) }
    }

    /// Where the provider for everything but the trail maker keeps its
    /// regions. Apart from the maker's, because earlier builds filled it with
    /// regions that hold no roads, which the maker routes over.
    static func trailsDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("TrailGraphTrails", isDirectory: true)
    }

    /// A region's graph: from the squares when they answer, and otherwise from
    /// Overpass, unless Overpass has asked to be left alone.
    ///
    /// - Parameters:
    ///   - retryDeadline: read right before Overpass is asked, and told of a
    ///     `429` Overpass sent, never of the refusal read from it.
    ///   - clock: read afresh each time, because both the squares and Overpass
    ///     are waited on in between.
    nonisolated static func fetchRegion(
        _ key: TrailGraphRegion,
        squares: TrailGraphSquareLibrary?,
        retryDeadline: OverpassRetryDeadline,
        clock: @Sendable () -> Date,
        endpoint: URL,
        transport: Transport
    ) async throws -> TrailGraph {
        try Task.checkCancellation()
        if let prebuilt = await squares?.graph(for: key) { return prebuilt }
        // A region given up on while the squares were asked must not go on to
        // ask Overpass for nobody.
        try Task.checkCancellation()
        if let delay = retryDeadline.delay(at: clock()) {
            throw TrailGraphProviderError.rateLimited(retryAfter: delay)
        }
        do {
            return try await fetchGraph(for: key, endpoint: endpoint, transport: transport)
        } catch TrailGraphProviderError.rateLimited(let delay) {
            throw TrailGraphProviderError.rateLimited(retryAfter: retryDeadline.refuse(for: delay, at: clock()))
        }
    }
}

private extension OverpassTrailGraphProvider {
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
        // The box the squares read a region by.
        let request = OverpassRequest.post(
            query(for: TrailGraphSquareLibrary.bounds(of: key)),
            to: endpoint,
            awaiting: queryTimeoutSeconds
        )
        let response = try await transport(request)
        return try decodeGraph(from: OverpassRequest.body(of: response))
    }

    nonisolated private static func query(for box: GridBox) -> String {
        """
        [out:json][timeout:\(queryTimeoutSeconds)];
        way["highway"~"^(\(TrailGraphHighway.all.joined(separator: "|")))$"](\(box.overpassLiteral))->.ways;
        rel(bw.ways)["route"="hiking"]->.routes;
        node(w.ways)->.wayNodes;
        (.ways;.routes;.wayNodes;);
        out body;
        """
    }
}
