//
//  OfflineTileDownloader.swift
//  OpenHikes
//
//  Downloads the map tiles covering a route's bounding box into `TileCache`,
//  under the keys the map looks up, so the route can be viewed offline.
//

import CoreLocation
import Foundation
import OpenHikesData
import os

@Observable
final class OfflineTileDownloader {
    /// `nonisolated`: logged from task-group children, off the main actor.
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "OfflineDownload")

    enum Phase: Equatable {
        case idle
        case downloading
        /// Planned, but the provider's durable ceiling has no room for it.
        /// Waits for the hiker to approve freeing space
        /// (``confirmReclaimingSpace()``) or to cancel, with nothing fetched or
        /// deleted.
        case needsSpace(SpaceShortfall)
        case finished
        /// Shown to the hiker as it is, so each site words it with
        /// `String(localized:)`. A bare literal here never reaches the String
        /// Catalog.
        case failed(String)
    }

    /// A plan held while the user decides whether to free space for it.
    struct PendingRun {
        /// The whole plan, which is what reclaiming must leave alone.
        let tiles: [Tile]
        /// What the run still has to fetch once space is made.
        let outstanding: [Tile]
        let source: ActiveTileSource
        let shortfall: SpaceShortfall
        let generation: Int
    }

    /// How a run records the coverage it verified, against the hike that asked
    /// for it (``OfflineDownloadClaim``). Bound at the start and not read back
    /// at the end, because a run outlives its screen. A closure, so the store
    /// and the merge rule stay out of the tile code.
    typealias Claim = @MainActor (OfflineDownloadRecord) throws(OfflineDownloadClaim.Failure) -> Void

    /// What one tile's task carries back out of the group.
    nonisolated private struct SaveResult: Sendable {
        let key: String
        let saved: Bool
    }

    /// A reservation's identity, apart from the run's generation, which
    /// planning and confirmation share, and from the system's handle, which it
    /// may reuse.
    nonisolated private struct BackgroundTimeGrant: Equatable, Sendable {
        let owner: UUID
        let token: BackgroundTimeToken
    }

    private(set) var phase: Phase = .idle
    /// Tiles actually saved so far, not tiles attempted, which would fill the
    /// bar however few were written.
    private(set) var completed = 0
    private(set) var total = 0
    /// Coverage produced by the latest completed run
    /// (``coverage(savedKeys:plannedCount:source:footprint:)``).
    private(set) var completedRecord: OfflineDownloadRecord?

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private var task: Task<Void, Never>?
    /// The most recently started run, kept past a `cancel()` that clears
    /// `task`, so that a suite can wait for an abandoned run's tail.
    private(set) var lastRun: Task<Void, Never>?
    /// Continuations parked in ``waitForPlanning()``, resumed by
    /// ``finishPlanning()``.
    private var planningWaiters: [CheckedContinuation<Void, Never>] = []
    /// Bumped on every `start()` and `cancel()`, so a stale run can tell it is
    /// no longer current and leaves the newer one's state alone.
    private var generation = 0
    private let isOnline: @Sendable () -> Bool
    /// Injectable, because the app's gate is shared with the map, and a suite
    /// measuring this downloader's window would measure the map's loads too.
    private let gate: TileLoadGate
    private let saveTile: @Sendable (String, URL) async -> Bool
    /// Where this downloader announces a run, so that what deletes durable
    /// tiles can stand it down.
    private let registry: OfflineDownloadRegistry
    /// Where the current run's coverage is recorded. `nil` until the first
    /// download.
    private var claim: Claim?
    /// What a previous run already saved and claimed for this hike. Narrowed
    /// during planning to the claims whose files are still on disk.
    private var resumedKeys: Set<String> = []
    private let durableKeys: DurableCheck
    /// Keys saved by this run and already committed, so a batch claim sends
    /// only what is new.
    private var claimedKeys: Set<String> = []
    /// The box the current run was planned over, stamped on every record it
    /// claims. Kept from planning, because the trail may be redrawn while its
    /// map downloads (``OfflineDownloadRecord/footprint``).
    private var footprint: OfflineDownloadFootprint?
    let quota: QuotaBroker
    /// A plan waiting on the space confirmation. Cleared by every path that
    /// leaves ``Phase/needsSpace(_:)``.
    var pendingRun: PendingRun?

    /// The shallowest zoom to save: the whole route at a glance.
    nonisolated static let minZoom = 10
    /// Soft cap on tiles. Deeper zoom levels are dropped once it is exceeded.
    nonisolated static let tileBudget = 4000

    /// How many tiles are kept in flight in the task group: a pipelining
    /// window, not the concurrency cap, which is ``TileLoadGate``'s. A little
    /// wider than the gate's background share, so that one is ready when a slot
    /// frees.
    nonisolated static let inFlightWindow = 5

    /// How many newly saved tiles are claimed at a time: the most a killed run
    /// leaves unclaimed. Not smaller, because each claim is a SwiftData
    /// `save()` on the main actor, and a run of 4,000 tiles makes 32 at this
    /// size.
    nonisolated static let defaultClaimBatchSize = 125

    /// Where this run asks not to be suspended halfway through.
    private let backgroundTime: BackgroundTimeReservation
    /// Injectable, because the fixture routes plan too few tiles for a suite to
    /// see a claim made mid-run.
    let claimBatchSize: Int
    /// The grant currently held. `nil` between runs, and for a run the system
    /// refused.
    private var backgroundTimeGrant: BackgroundTimeGrant?

    init(
        gate: TileLoadGate = .shared,
        isOnline: @escaping @Sendable () -> Bool = { TileCache.shared.isOnline },
        quota: QuotaBroker = .standard,
        registry: OfflineDownloadRegistry = .shared,
        backgroundTime: BackgroundTimeReservation = .default,
        claimBatchSize: Int = defaultClaimBatchSize,
        durableKeys: @escaping DurableCheck = standardDurableCheck,
        saveTile: @escaping @Sendable (String, URL) async -> Bool = { key, url in
            await TileCache.shared.saveTileDurably(forKey: key, url: url)
        }
    ) {
        self.gate = gate
        self.isOnline = isOnline
        self.quota = quota
        self.registry = registry
        self.backgroundTime = backgroundTime
        self.claimBatchSize = max(1, claimBatchSize)
        self.durableKeys = durableKeys
        self.saveTile = saveTile
    }

    /// Plans and downloads the tiles covering `route` from `source`, down to
    /// the provider's deepest real zoom level, off the main actor.
    ///
    /// A source whose provider forbids bulk downloads is refused here, not only
    /// where the button is drawn, because ``TileProvider/supportsBulkDownload``
    /// is a promise to the tile host.
    /// - Parameter claim: Where this run's coverage is recorded; see ``Claim``.
    ///   Not defaulted, because tiles nothing claims may be deleted at the next
    ///   launch.
    func start(
        route: [RouteCoordinate],
        source: ActiveTileSource,
        alreadySaved: Set<String> = [],
        claim: @escaping Claim
    ) {
        guard phase != .downloading else { return }
        guard source.permitsBulkDownload else {
            phase = .failed(String(localized: "This map source doesn’t allow offline downloads."))
            return
        }
        guard route.count > 1 else {
            phase = .failed(String(localized: "No route to save."))
            return
        }
        guard isOnline() else {
            phase = .failed(String(localized: "You’re offline — connect to save tiles."))
            return
        }

        generation += 1
        let currentGeneration = generation
        resumedKeys = alreadySaved
        // Not from zero, so that the bar measures the map and not this attempt
        // at it.
        completed = alreadySaved.count
        total = 0
        completedRecord = nil
        footprint = nil
        pendingRun = nil
        self.claim = claim
        phase = .downloading
        // Announced before planning, so a deletion that starts meanwhile stands
        // it down.
        registry.track(self)
        let maxZoom = max(source.maximumZ, Self.minZoom)
        // Before the task starts, for a hiker who taps Save and locks the phone
        // at once.
        let grant = reserveBackgroundTime()
        // `self` strongly: with `[weak self]`, a screen released before this
        // task starts left a run that never began and a grant nobody gave back.
        task = Task { [self] in
            // *This run's* grant, not whichever the downloader holds by now: a
            // cancelled run's tail can land after a restart took a new one.
            defer { releaseBackgroundTime(grant) }
            await prepareAndRun(
                route: route,
                source: source,
                maxZoom: maxZoom,
                generation: currentGeneration
            )
        }
        lastRun = task
    }

    private func prepareAndRun(
        route: [RouteCoordinate],
        source: ActiveTileSource,
        maxZoom: Int,
        generation: Int
    ) async {
        let plan: Plan
        do throws(CancellationError) {
            plan = try await Self.plannedTiles(
                for: route,
                maxZoom: maxZoom,
                providerID: source.providerID
            )
        } catch {
            // Planning was cancelled.
            abandonPlanning(generation: generation)
            return
        }
        guard generation == self.generation, !Task.isCancelled else {
            abandonPlanning(generation: generation)
            return
        }
        let tiles = plan.tiles
        footprint = plan.footprint
        guard !tiles.isEmpty else {
            phase = .failed(String(localized: "Nothing to save."))
            finishPlanning()
            return
        }
        // The whole plan is what `total` counts. What is fetched is the part an
        // earlier run did not both claim and leave on disk. Its claims may also
        // cover an older route, so only those in this plan count.
        guard await keepResumedKeysOnDisk(of: tiles, source: source, generation: generation) else { return }
        completed = resumedKeys.count
        let outstanding = tiles.filter { !resumedKeys.contains($0.cacheKey(providerID: source.providerID)) }
        total = tiles.count
        finishPlanning()

        guard !outstanding.isEmpty else {
            // All of it was claimed already, which is a finished download.
            // Reached when a run was killed on its last batch.
            phase = .finished
            return
        }

        // Asked before a tile is fetched, so a hiker who declines has lost
        // nothing.
        let shortfall = await spaceShortfall(
            tiles: tiles,
            fetching: outstanding,
            source: source
        )
        // Checked whichever way the answer went, because the quota read
        // suspends: a stale run going on into `run` would reset its
        // replacement's `claimedKeys`. A current run whose task was cancelled
        // is put to rest.
        guard generation == self.generation else { return }
        guard !Task.isCancelled else {
            phase = .idle
            return
        }
        if let shortfall {
            pendingRun = PendingRun(
                tiles: tiles,
                outstanding: outstanding,
                source: source,
                shortfall: shortfall,
                generation: generation
            )
            phase = .needsSpace(shortfall)
            return
        }

        await run(
            tiles: outstanding,
            source: source,
            generation: generation
        )
    }

    /// Frees the space the pending download needs and starts it. Only the
    /// confirmation raised by ``Phase/needsSpace(_:)`` calls this, and nothing
    /// else in the app authorizes deleting coverage a hike still claims.
    func confirmReclaimingSpace() {
        guard case .needsSpace = phase, let pending = pendingRun else { return }
        pendingRun = nil
        phase = .downloading
        // A grant of its own: the one `start` took went back when planning
        // stopped to ask.
        let grant = reserveBackgroundTime()
        task = Task { [self] in
            defer { releaseBackgroundTime(grant) }
            let plannedKeys = Set(
                pending.tiles.map { tile in
                    tile.cacheKey(providerID: pending.source.providerID)
                }
            )
            _ = await quota.reclaim(
                pending.source.providerID,
                plannedKeys,
                pending.shortfall.bytesToFree
            )
            guard pending.generation == generation, !Task.isCancelled else { return }
            await run(
                tiles: pending.outstanding,
                source: pending.source,
                generation: pending.generation
            )
        }
        lastRun = task
    }

    private func run(tiles: [Tile], source: ActiveTileSource, generation: Int) async {
        let saveTileCallback = saveTile
        let loadGate = gate
        var savedKeys = Set<String>()
        claimedKeys = []

        await withTaskGroup(of: SaveResult.self) { group in
            var pending = tiles.makeIterator()

            // One task in for every result out. An unbounded `addTask` loop
            // would put the whole tile budget on the host at once.
            func addNext() {
                guard let tile = pending.next() else { return }
                group.addTask {
                    await Self.save(
                        tile,
                        from: source,
                        through: loadGate,
                        using: saveTileCallback
                    )
                }
            }

            for _ in 0..<Self.inFlightWindow { addNext() }

            for await result in group {
                // A newer download has started: leave its state alone.
                guard generation == self.generation else {
                    group.cancelAll()
                    break
                }
                // In step with `savedKeys`, so the bar and "Saved N of M"
                // cannot disagree.
                if result.saved, savedKeys.insert(result.key).inserted {
                    completed = resumedKeys.count + savedKeys.count
                }
                if savedKeys.count - claimedKeys.count >= claimBatchSize {
                    guard claimBatch(of: savedKeys, source: source) else {
                        // The store refused. Going on would spend the hiker's
                        // connection on tiles nothing can claim.
                        group.cancelAll()
                        break
                    }
                }
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                addNext()
            }
        }

        await finalize(savedKeys: savedKeys, tiles: tiles, source: source, generation: generation)
    }

    /// Commits who the coverage belongs to, then says what the run came to. In
    /// that order, because a phase that says the map is saved is a promise a
    /// refused claim has already broken.
    ///
    /// `tiles` is what this run had left to fetch, so `isComplete` asks whether
    /// it closed the gap. With what earlier runs claimed that is the whole
    /// route, which is why it may write the complete record.
    ///
    /// A cancelled run claims nothing further, and keeps what its batches
    /// committed. Its requests still on the wire run to their end, because the
    /// map may be waiting on them, but `TileCache.saveTileDurably(forKey:url:)`
    /// files nothing for a caller that has stopped.
    private func finalize(
        savedKeys: Set<String>,
        tiles: [Tile],
        source: ActiveTileSource,
        generation: Int
    ) async {
        guard generation == self.generation else { return }
        guard !Task.isCancelled else {
            phase = .idle
            return
        }

        let sortedKeys = savedKeys.sorted()
        let isComplete = savedKeys.count == tiles.count
        let record = Self.coverage(
            savedKeys: sortedKeys,
            plannedCount: tiles.count,
            source: source,
            footprint: footprint
        )
        completedRecord = record

        if let record {
            do {
                try claim?(record)
            } catch {
                phase = .failed(Self.unclaimedMessage)
                return
            }
        }

        guard !isComplete else {
            phase = .finished
            return
        }
        // The bar's figures, not the gap's: counted against the gap, a resumed
        // run with 3,000 of 4,000 tiles on disk would say "Saved 500 of 1,000".
        let message = await failureMessage(
            savedCount: resumedKeys.count + sortedKeys.count,
            plannedCount: total,
            source: source
        )
        // Asked again, because the quota read suspends: a cancel during it has
        // put the phase to rest, and a restart owns it.
        guard generation == self.generation else { return }
        guard !Task.isCancelled else {
            phase = .idle
            return
        }
        phase = .failed(message)
    }
}

// MARK: - How far a run has got

extension OfflineTileDownloader {
    /// The tiles saved so far, for the hike screen's tile and VoiceOver
    /// (``percent(saved:of:locale:)``).
    var percentSaved: String { Self.percent(saved: completed, of: total) }

    /// `saved` of `total` tiles as the locale writes a whole percentage: "62%",
    /// "62 %".
    ///
    /// Rounded down, so it says 100% only once the last tile is saved. In whole
    /// tiles and not through a fraction, because 0.29 × 100 truncates to 28.
    static func percent(saved: Int, of total: Int, locale: Locale = .current) -> String {
        let whole = total > 0 ? min(100, saved * 100 / total) : 0
        return whole.formatted(.percent.locale(locale))
    }
}

// MARK: - Waiting on a run

extension OfflineTileDownloader {
    /// Test hook: waits for the latest run, a cancelled one's tail included.
    func waitForCurrentRun() async {
        await lastRun?.value
    }

    /// Test hook: waits until planning has published its tile count or given
    /// up.
    func waitForPlanning() async {
        guard phase == .downloading, total == 0 else { return }
        await withCheckedContinuation { continuation in
            planningWaiters.append(continuation)
        }
    }

    /// Releases `waitForPlanning()` waiters. Called on every path that leaves
    /// planning, so none is stranded.
    private func finishPlanning() {
        let waiters = planningWaiters
        planningWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Ends planning that will not go on, for the run of `generation`: puts the
    /// phase to rest and releases the waiters.
    ///
    /// A stale run touches neither. ``cancel()``, which made it stale, has done
    /// both, and any waiter parked since is waiting on the run that replaced
    /// it.
    private func abandonPlanning(generation: Int) {
        guard generation == self.generation else { return }
        if phase == .downloading, total == 0 {
            phase = .idle
        }
        finishPlanning()
    }
}

// MARK: - Checking a resume against the disk

extension OfflineTileDownloader {
    /// Which of the keys a previous run claimed still have a durable file.
    /// Injected, because the live one reads `TileCache.shared`, which no suite
    /// may.
    typealias DurableCheck = @Sendable (Set<String>) async throws(CancellationError) -> Set<String>

    /// The answer of `TileCache.shared`, where the default save writes, except
    /// in a hosted suite. There it finds nothing, so a resumed run fetches its
    /// whole plan, as the app does on a disk that holds none of it.
    ///
    /// `isHostingTests` and not `isRunningTests`: a UI-automation launch saves
    /// to `TileCache.shared` as the app does, so it checks there too.
    static var standardDurableCheck: DurableCheck {
        if AppLaunchEnvironment.isHostingTests {
            return findingNothing
        }
        return { keys throws(CancellationError) in try await TileCache.shared.durableKeys(among: keys) }
    }

    nonisolated private static func findingNothing(_: Set<String>) -> Set<String> {
        []
    }

    /// Narrows the resumed keys to those among `tiles` whose files are still on
    /// disk, which a claim can outlive (``TileCache/durableKeys(among:)``), and
    /// says whether the run should go on. One superseded or cancelled meanwhile
    /// abandons planning.
    private func keepResumedKeysOnDisk(of tiles: [Tile], source: ActiveTileSource, generation: Int) async -> Bool {
        let claimed = resumedKeys.intersection(tiles.map { $0.cacheKey(providerID: source.providerID) })
        var present: Set<String> = []
        if !claimed.isEmpty {
            do throws(CancellationError) {
                present = try await durableKeys(claimed)
            } catch {
                // Cancelled, which the guard below reads as well.
            }
        }
        guard generation == self.generation, !Task.isCancelled else {
            abandonPlanning(generation: generation)
            return false
        }
        resumedKeys = present
        return true
    }
}

// MARK: - Claiming coverage as it lands

extension OfflineTileDownloader {
    /// Commits the keys saved since the last batch, and says whether it stuck.
    ///
    /// The phase is untouched: ``Phase/downloading`` promises nothing, and
    /// ``Phase/finished`` is said once, in `finalize`, after the last claim.
    ///
    /// Partial by construction, because it lists exact keys. The complete
    /// record, when the run earns it, replaces the partials
    /// (``Hike/mergeOfflineDownload(_:)``).
    private func claimBatch(of savedKeys: Set<String>, source: ActiveTileSource) -> Bool {
        let pending = savedKeys.subtracting(claimedKeys)
        guard !pending.isEmpty, let claim else { return true }
        let record = OfflineDownloadRecord(
            providerID: source.providerID,
            maxZoom: source.maximumZ,
            savedTileKeys: pending.sorted(),
            footprint: footprint
        )
        do {
            try claim(record)
        } catch {
            return false
        }
        claimedKeys.formUnion(pending)
        return true
    }

    /// One tile, fetched straight into durable storage. `nonisolated static`,
    /// so that a task-group child runs off the main actor without capturing the
    /// downloader.
    nonisolated private static func save(
        _ tile: Tile,
        from source: ActiveTileSource,
        through gate: TileLoadGate,
        using saveTile: @Sendable (String, URL) async -> Bool
    ) async -> SaveResult {
        let key = tile.cacheKey(providerID: source.providerID)
        guard let url = tile.url(from: source.urlTemplate) else { return SaveResult(key: key, saved: false) }
        // At `.background`, so the map's own loads go first.
        do {
            try await gate.acquire(.background)
        } catch {
            return SaveResult(key: key, saved: false)
        }
        // A download stopped just as a slot was handed over still holds it, and
        // must not make the request.
        var saved = false
        if !Task.isCancelled {
            // Durably: a browsed tile is one the OS may reclaim.
            saved = await saveTile(key, url)
        }
        await gate.release(.background)
        #if DEBUG
        if saved {
            Self.logger.debug("Bulk-saved tile \(key, privacy: .public)")
        }
        #endif
        return SaveResult(key: key, saved: saved)
    }
}

// MARK: - Stopping, and the background time a run holds

extension OfflineTileDownloader {
    /// Stops the current run and puts everything back to rest.
    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        phase = .idle
        completed = 0
        total = 0
        completedRecord = nil
        pendingRun = nil
        // Forgotten, not undone: what the batches committed stays committed,
        // and the next `start()` is told what the hike already has.
        resumedKeys = []
        claimedKeys = []
        // Here as well as in the task's tail, which may not run promptly while
        // the system is counting.
        releaseBackgroundTime(backgroundTimeGrant)
        finishPlanning()
    }

    /// Asks the system not to suspend this run, and hands the run its own
    /// grant. A refusal is not a failure: the download stalls when the phone
    /// locks and goes on when the app returns.
    private func reserveBackgroundTime() -> BackgroundTimeGrant? {
        // An older grant goes back first: an unreturned one is charged against
        // the app.
        releaseBackgroundTime(backgroundTimeGrant)
        let owner = UUID()
        guard let token = backgroundTime.begin({ [weak self] in
            // The system is about to take the time back, and an app still
            // running then is killed. An ended grant's late callback must leave
            // the space prompt and a confirmed run alone, though they share its
            // plan's generation.
            guard let self, backgroundTimeGrant?.owner == owner else { return }
            cancel()
        }) else { return nil }
        let grant = BackgroundTimeGrant(owner: owner, token: token)
        backgroundTimeGrant = grant
        return grant
    }

    /// Gives `grant` back, once, and only while it is still the one held. The
    /// task's tail and ``cancel()`` both call it. The owner tells reservations
    /// apart when the system reuses a token.
    private func releaseBackgroundTime(_ grant: BackgroundTimeGrant?) {
        guard let grant, grant == backgroundTimeGrant else { return }
        backgroundTimeGrant = nil
        backgroundTime.end(grant.token)
    }
}
