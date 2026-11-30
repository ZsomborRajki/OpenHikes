//
//  OfflineTileDownloader.swift
//  OpenHikes
//
//  Pre-fetches the map tiles covering a route's bounding box across a range of
//  zoom levels and primes `TileCache` with them, so the route can be viewed
//  offline later. Tiles are stored under the exact keys the map renderer looks
//  up (`providerID/z/x/y`), so a warmed cache is served transparently.
//

import CoreLocation
import Foundation
import OpenHikesData
import os

@Observable
final class OfflineTileDownloader {
    /// `nonisolated`: logged from within `group.addTask`, which runs off the
    /// main actor.
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "OfflineDownload")

    enum Phase: Equatable {
        case idle
        case downloading
        /// Planned, but the provider's durable ceiling has no room for it.
        /// Waits for the user to approve freeing space — see
        /// ``confirmReclaimingSpace()`` — or to cancel. Nothing has been
        /// fetched or deleted at this point.
        case needsSpace(SpaceShortfall)
        case finished
        /// Said to the hiker as it is, so each site words it with
        /// `String(localized:)`: a bare literal here was drawn but never
        /// reached the String Catalog (#1028).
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

    /// How a run records the coverage it verified, against the hike that
    /// asked for it — see ``OfflineDownloadClaim``.
    ///
    /// Bound at ``start(route:source:claim:)`` rather than read back when the
    /// run ends, which is what gives ownership a lifetime of its own: the
    /// hike is decided by the tap, and the download keeps writing durable
    /// tiles long after the screen that started it has been dismissed. A
    /// closure rather than the ``Hike`` itself so this stays a tile
    /// subsystem — the store, its sidecar and the merge rule live on the
    /// other side of the seam, the same way the transport and the save do.
    typealias Claim = @MainActor (OfflineDownloadRecord) throws(OfflineDownloadClaim.Failure) -> Void

    /// What one tile's task carries back out of the group. `nonisolated`, like
    /// ``Tile``, because it crosses out of a child task.
    nonisolated private struct SaveResult: Sendable {
        let key: String
        let saved: Bool
    }

    /// A reservation's identity is independent of the download generation
    /// (shared by planning and confirmation) and of the system's handle.
    nonisolated private struct BackgroundTimeGrant: Equatable, Sendable {
        let owner: UUID
        let token: BackgroundTimeToken
    }

    private(set) var phase: Phase = .idle
    /// Tiles actually saved so far — not tiles attempted.
    ///
    /// The difference is the whole point: attempts always reach `total`, so a
    /// progress bar driven by them fills to 100% however many tiles were
    /// really written. A bar that stalls is telling the truth about a download
    /// that has stopped saving anything.
    private(set) var completed = 0
    private(set) var total = 0
    /// Coverage produced by the latest completed run. Complete runs omit the
    /// explicit keys; partial runs carry only keys verified on durable storage.
    private(set) var completedRecord: OfflineDownloadRecord?

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private var task: Task<Void, Never>?
    /// The most recently started run, kept past a `cancel()` that clears
    /// `task`. Read only by ``waitForCurrentRun()`` and by suites: an
    /// abandoned run's tail is exactly what the cancellation tests are about,
    /// and without a handle on it the only way to wait for one is to sleep and
    /// hope — and a restart test needs the abandoned run's handle after the
    /// restart has replaced it here.
    private(set) var lastRun: Task<Void, Never>?
    /// Continuations parked in ``waitForPlanning()``, resumed by
    /// ``finishPlanning()``.
    private var planningWaiters: [CheckedContinuation<Void, Never>] = []
    /// Bumped on every `start()`/`cancel()` so a stale `run()` from a prior,
    /// cancelled download can tell it's no longer current and skip mutating
    /// state that now belongs to a newer download.
    private var generation = 0
    private let isOnline: @Sendable () -> Bool
    /// Injectable for the same reason the transport is: the app's gate is a
    /// singleton shared with the map, and a suite that measured this
    /// downloader's own in-flight window through it would be measuring
    /// whatever else happened to be loading tiles at the time.
    private let gate: TileLoadGate
    private let saveTile: @Sendable (String, URL) async -> Bool
    /// Where this downloader announces a run, so the storage actions that
    /// delete durable tiles can stand it down first — see
    /// ``OfflineDownloadRegistry``.
    private let registry: OfflineDownloadRegistry
    /// Where the current run's coverage is recorded, handed over by the
    /// `start` that began it and outliving whatever screen that was. `nil`
    /// until the first download, which is the only state in which a finished
    /// run has nothing to claim to.
    private var claim: Claim?
    /// What a previous run already saved and claimed for this hike, so this
    /// one neither re-fetches it nor forgets it. Empty for a first attempt.
    /// Narrowed during planning to the claims whose files are still on disk.
    private var resumedKeys: Set<String> = []
    private let durableKeys: DurableCheck
    /// Keys saved by this run and already committed, so a batch claim sends
    /// only what is new. The merge would union them anyway — this is about not
    /// handing a four-thousand-element array to the store thirty-two times.
    private var claimedKeys: Set<String> = []
    /// The box the current run was planned over, stamped on every record it
    /// claims. Kept from planning rather than read off the hike at claim time:
    /// a trail redrawn while its map downloads still gets the tiles planned
    /// for the line it had, and the claim has to say so — see
    /// ``OfflineDownloadRecord/footprint``.
    private var footprint: OfflineDownloadFootprint?
    let quota: QuotaBroker
    /// A plan waiting on the space confirmation. Cleared by every path that
    /// leaves ``Phase/needsSpace(_:)``.
    var pendingRun: PendingRun?

    /// The shallowest zoom to save (whole-route overview). `nonisolated`: a
    /// plain constant read from the `nonisolated` tile-enumeration functions.
    nonisolated static let minZoom = 10
    /// Soft cap on tiles — deeper zoom levels are dropped once exceeded, so a huge
    /// route doesn't try to fetch hundreds of thousands of tiles.
    nonisolated static let tileBudget = 4000

    /// How many tiles are kept in flight in the task group at once — a
    /// pipelining window, not a concurrency cap. What actually limits how many
    /// are under way at once is ``TileLoadGate``, shared with the map's own
    /// tile loads; tasks beyond its background share simply park on it.
    /// Keeping this a little wider than that share means there's always one
    /// ready to go the moment a slot frees.
    nonisolated static let inFlightWindow = 5

    /// How many newly saved tiles are claimed at a time.
    ///
    /// **This is the number that decides what a killed run is sure to keep.**
    /// A run's tiles used to be claimed once, at the end, so a process evicted
    /// at 90% of four thousand tiles had claimed none of them. No hike owned
    /// them, which left them cache residue the launch trim may evict.
    /// Claiming as they land caps that unclaimed tail at this many tiles
    /// instead of the whole run, and a tile of it still on disk when the next
    /// attempt reaches it is kept without a fetch.
    ///
    /// Not smaller, because each claim is a SwiftData `save()` on the main
    /// actor: per tile it would be four thousand commits in a run, which is
    /// the hiker's scrolling paying for the download's durability. Not larger,
    /// because the point is bounding the tail. At 4000 tiles this is at most
    /// 32 commits, and at most 125 tiles a kill leaves unclaimed.
    nonisolated static let defaultClaimBatchSize = 125

    /// Where this run asks not to be suspended halfway through — see
    /// ``BackgroundTimeReservation``.
    private let backgroundTime: BackgroundTimeReservation
    /// Injectable for the reason the gate and the transport are: a suite
    /// asserting that a run claims *mid-flight* needs a plan with several
    /// batches in it, and the fixture routes plan far fewer tiles than a real
    /// one. Raising the route's size instead would make every such test a
    /// thousand injected saves to watch two commits.
    let claimBatchSize: Int
    /// The grant currently held, so the run can give it back exactly once.
    /// `nil` between runs and for a run the system refused — the same state
    /// as far as `releaseBackgroundTime(_:)` is concerned.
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

    /// Begins preparing and downloading the tiles covering `route` from
    /// `source`, saving detail down to the provider's deepest real zoom level.
    /// Route conversion and tile enumeration stay off the main actor.
    ///
    /// A source whose provider forbids bulk downloads is refused here, not
    /// only where the button is drawn: ``TileProvider/supportsBulkDownload``
    /// is a promise to the tile host rather than a UI affordance, so the code
    /// that would do the fetching has to be the thing that keeps it.
    /// - Parameter claim: Where this run's verified coverage is recorded and
    ///   committed when it ends — see ``Claim``. Required rather than
    ///   defaulted: tiles nothing claims are cache residue the launch trim
    ///   may evict, so every caller has to say where the map it is about to
    ///   spend a connection on belongs.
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
        // Seeded rather than started at zero, so the bar measures the map
        // rather than this attempt at it. A resumed run that fetches the last
        // thousand tiles of four thousand has saved four thousand as far as
        // the hiker is concerned, and a progress bar that restarted at zero
        // for the final quarter would be the app forgetting what it kept.
        completed = alreadySaved.count
        total = 0
        completedRecord = nil
        footprint = nil
        pendingRun = nil
        self.claim = claim
        phase = .downloading
        // Announced before the first tile is planned, so a deletion that
        // starts while this run is in flight stands it down rather than
        // racing its completion for the manifest.
        registry.track(self)
        let maxZoom = max(source.maximumZ, Self.minZoom)
        // Before the task starts rather than inside it, so a hiker who taps
        // Save and locks the phone in the same second is already covered.
        let grant = reserveBackgroundTime()
        // `self` strongly: the run outlives its screen, including a screen
        // released before this task starts — which `[weak self]` turned into
        // a run that never began and a grant nobody gave back.
        task = Task { [self] in
            // Whatever the run did — finished, failed, was superseded or was
            // cancelled out from under itself — *this run's* grant goes back
            // here, not whichever the downloader holds by now: a cancelled
            // run's tail can land after a restart took a new one (#876).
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
            // Planning was cancelled. `cancel()` already moved the phase to
            // `.idle`; anything else that cancelled the task would otherwise
            // strand the UI on "Preparing offline tiles…" forever.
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
        // **The gap, not the plan.** The whole grid is what the map needs and
        // is what `total` counts; what this run has to *fetch* is whatever a
        // previous run did not already put on disk and claim. Filtered after
        // planning rather than instead of it, because the plan is what says
        // how big the map is — a resumed run that measured itself against the
        // gap would report a four-thousand-tile map as a thousand-tile one.
        // Partial records may also cover an older route. Only saved keys in
        // this plan contribute to its progress.
        //
        // **And the disk, not the claim** — see ``keepResumedKeysOnDisk(of:source:generation:)``.
        guard await keepResumedKeysOnDisk(of: tiles, source: source, generation: generation) else { return }
        completed = resumedKeys.count
        let outstanding = tiles.filter { !resumedKeys.contains($0.cacheKey(providerID: source.providerID)) }
        total = tiles.count
        finishPlanning()

        guard !outstanding.isEmpty else {
            // Everything this run was asked for is already on disk and already
            // claimed, which is a finished download rather than an empty one.
            // Reachable when a run was killed on its last batch.
            phase = .finished
            return
        }

        // A provider whose terms cap durable storage may not have room for
        // this. Asked before a single tile is fetched, so a user who declines
        // has cost nothing and lost nothing.
        let shortfall = await spaceShortfall(
            tiles: tiles,
            fetching: outstanding,
            source: source
        )
        // Checked whichever way the answer went: the quota read enumerates
        // storage off the main actor, and a cancel and restart during it own
        // the downloader now. A stale run that went on into `run` would reset
        // the replacement's `claimedKeys` before its first generation check
        // (#1229). A current run whose task was cancelled anyway is put to
        // rest, as `finalize` puts one, rather than left advertising a
        // download that will not go on.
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

    /// Frees the space the pending download needs and starts it.
    ///
    /// The only caller is the confirmation raised by ``Phase/needsSpace(_:)``,
    /// and it is the only thing in the app that authorizes deleting offline
    /// coverage a hike still claims.
    func confirmReclaimingSpace() {
        guard case .needsSpace = phase, let pending = pendingRun else { return }
        pendingRun = nil
        phase = .downloading
        // A grant of its own: the one `start` took went back when planning
        // stopped to ask, and a hiker who taps to free space and locks the
        // phone is the same hiker `start` reserves for (#882).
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

            // The window is one task in for every result out, rather than an
            // in-flight tally kept by hand. `withDiscardingTaskGroup` would be
            // shorter still, but it has no `next()` to hang the refill off, and
            // an unbounded `addTask` loop would put the whole tile budget on
            // the host at once.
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
                // A newer download has started since this task began — stop touching
                // its state and let the group drain/cancel our remaining children.
                guard generation == self.generation else {
                    group.cancelAll()
                    break
                }
                // Kept in step with `savedKeys` rather than counted separately,
                // so the bar and the "Saved N of M" message can't disagree.
                if result.saved, savedKeys.insert(result.key).inserted {
                    completed = resumedKeys.count + savedKeys.count
                }
                // Claimed as they land, which is the whole of this change: a
                // process evicted between here and `finalize` used to leave
                // every tile the run had fetched unclaimed: cache residue the
                // launch trim may evict.
                if savedKeys.count - claimedKeys.count >= claimBatchSize {
                    guard claimBatch(of: savedKeys, source: source) else {
                        // The store refused. Carrying on would spend the
                        // hiker's connection on tiles nothing can claim — cache
                        // residue the launch trim may evict — so the run stops
                        // here rather than at the end.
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

    /// Publishes what the run produced, and commits who it belongs to first.
    ///
    /// The order is the point: every tile counted here is already on durable
    /// storage, and one no hike claims is cache residue the launch trim may
    /// evict. A phase saying the map was saved, published ahead of the claim,
    /// is a promise a refused commit — or a hike deleted while this ran — has
    /// already broken. See ``OfflineDownloadClaim``.
    ///
    /// **This is no longer the only claim a run makes** — see
    /// ``claimBatch(of:source:)`` — but it is still the only one that
    /// *promises* anything, and it is the only one that can produce the
    /// complete record. Two consequences worth knowing:
    ///
    /// - `tiles` is the outstanding gap rather than the whole plan, so
    ///   `isComplete` asks whether this run closed the gap. The failure
    ///   message alone counts the whole plan, as the bar does. Gap closed plus
    ///   whatever a previous run claimed is the whole route, which is why the
    ///   complete record — the one that re-derives the grid and supersedes
    ///   every partial — is still correct to write here.
    /// - A cancelled run claims nothing *further*. What its batches already
    ///   committed stays committed, because those tiles are genuinely on disk
    ///   and a resumed run should not pay for them twice. The most a cancel
    ///   can strand is the batch saved since the last claim, and a tile
    ///   whose filing had already begun when the cancel landed. The window's
    ///   requests still on the wire run to their end, holding their gate
    ///   slots until they do, because the map may be waiting on the same
    ///   fetch, but `TileCache.saveTileDurably(forKey:url:)` files nothing
    ///   for a caller that has stopped (#1825).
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
        // **The bar's figures, not the gap's.** `isComplete` and the record
        // above are about what this run had to fetch; the message is about
        // the map, and says what the bar last showed. Counted against the
        // gap, a resumed run that had three thousand of four thousand tiles
        // on disk said "Saved 500 of 1,000", or "Couldn't save any tiles"
        // before its first new one.
        let message = await failureMessage(
            savedCount: resumedKeys.count + sortedKeys.count,
            plannedCount: total,
            source: source
        )
        // Asked again on the far side of the quota read, which suspends: a
        // cancel during it has already put the phase to rest, and a restart
        // owns it outright. Published over a cancel, the old run's failure
        // reported one the hiker never had; over a restart, it failed a
        // download still in flight, which the registry then no longer stood
        // down (#1229).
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
    /// The tiles saved so far, for the hike screen's tile, which draws this
    /// and has VoiceOver read it — see ``percent(saved:of:locale:)``.
    var percentSaved: String { Self.percent(saved: completed, of: total) }

    /// `saved` of `total` tiles as the locale writes a whole percentage:
    /// "62%", "62 %".
    ///
    /// Rounded down, so a download says 100% only once its last tile is
    /// saved. Rounded to the nearest, as every completion figure is
    /// (``WidgetFormat/percent(_:locale:)``), 199 of 200 would already say it.
    ///
    /// Counted in whole tiles rather than through a fraction, whose
    /// truncation drew 29 of 100 as "28%": 0.29 × 100 is 28.999999999999996.
    /// And the integer is what is formatted, as `WidgetFormat` formats its
    /// own, so the figure drawn is the one spoken. The tile used to truncate
    /// what it drew and round, half to even, what it spoke, so at 249 of 250
    /// it showed "99%" and VoiceOver said "100%".
    static func percent(saved: Int, of total: Int, locale: Locale = .current) -> String {
        let whole = total > 0 ? min(100, saved * 100 / total) : 0
        return whole.formatted(.percent.locale(locale))
    }
}

// MARK: - Waiting on a run

// Out of the class for the reason the two extensions below are: its body is
// at `type_body_length`, and these hooks were what #876's fix tipped over.
extension OfflineTileDownloader {
    /// Test/support hook that waits for the latest run without polling time —
    /// including one that has been cancelled, whose tail is still unwinding.
    func waitForCurrentRun() async {
        await lastRun?.value
    }

    /// Test/support hook that waits until planning has published its tile count
    /// or given up. Continuation-based rather than a `Task.yield()` spin: this
    /// is awaited from the main actor, which is exactly where a spin would
    /// compete with the work it is waiting for.
    func waitForPlanning() async {
        guard phase == .downloading, total == 0 else { return }
        await withCheckedContinuation { continuation in
            planningWaiters.append(continuation)
        }
    }

    /// Releases `waitForPlanning()` waiters. Called on every path that leaves
    /// the planning stage, successfully or not, so a waiter is never stranded.
    private func finishPlanning() {
        let waiters = planningWaiters
        planningWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Ends planning that will not go on, for the run of `generation`: puts
    /// the phase to rest and releases the waiters, but only while that run is
    /// still the current one.
    ///
    /// A stale run touches neither. Only ``cancel()`` makes a run stale while
    /// it plans (`start()` refuses while one is downloading), and it has
    /// already put the phase to rest and released every waiter parked for
    /// that run. Any parked since are waiting on the run that replaced it,
    /// whose planning may still be out: released here, ``waitForPlanning()``
    /// came back with no tiles counted. A current run whose task was
    /// cancelled some other way is put to rest, rather than leaving the UI on
    /// "Preparing offline tiles…".
    private func abandonPlanning(generation: Int) {
        guard generation == self.generation else { return }
        if phase == .downloading, total == 0 {
            phase = .idle
        }
        finishPlanning()
    }
}

// MARK: - Checking a resume against the disk

// Out of the class for the reason the extensions around it are: its body is
// at `type_body_length`. Same file, so it can read `resumedKeys`.
extension OfflineTileDownloader {
    /// Which of the keys a previous run claimed still have a durable file —
    /// see ``TileCache/durableKeys(among:)``. Injected for the reason the
    /// save is: the live one reads `TileCache.shared`, which no suite may.
    typealias DurableCheck = @Sendable (Set<String>) async throws(CancellationError) -> Set<String>

    /// The answer of `TileCache.shared`, the store the default save writes
    /// into, except in a hosted suite, where that is the test host's own tile
    /// store and no suite may read it.
    ///
    /// There the default finds nothing, which is what the app finds on a disk
    /// that holds none of the claimed tiles, so a resumed run fetches its
    /// whole plan. It never takes a claim at its word, which the app never
    /// does: a suite whose run skips claimed tiles saves them in its own
    /// ``TileSandbox`` and checks that, through the same
    /// ``TileCache/durableKeys(among:)`` (`OfflineDownloadResumeTests`).
    ///
    /// `isHostingTests` rather than the `isRunningTests` of
    /// ``QuotaBroker/standard``: a UI-automation launch is the app itself,
    /// whose default save writes to `TileCache.shared`, so checking that store
    /// is the pairing the app ships.
    static var standardDurableCheck: DurableCheck {
        if AppLaunchEnvironment.isHostingTests {
            return findingNothing
        }
        return { keys throws(CancellationError) in try await TileCache.shared.durableKeys(among: keys) }
    }

    nonisolated private static func findingNothing(_: Set<String>) -> Set<String> {
        []
    }

    /// Narrows the resumed keys to those among `tiles` whose files are still
    /// on disk, and says whether the run that asked should go on.
    ///
    /// A claim can outlive its file: the durable directory is not in the
    /// device backup, so a restored phone brings a hike's partial record back
    /// without its tiles. A claimed tile is skipped only once its file is
    /// found, and one that is gone goes back into the gap. Asked off the main
    /// actor, and answered only to a run that is still current and not
    /// cancelled. Otherwise planning is abandoned as it is when the plan
    /// itself comes back too late — see ``abandonPlanning(generation:)``.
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

/// The batch claim, in a same-file extension.
///
/// `OfflineTileDownloader` is at SwiftLint's `type_body_length` limit — PR
/// #484 moved `cancel()` out for the same reason — and this is the member that
/// tipped it over again. Same file rather than a neighbouring one because
/// `private` is file-scoped: an extension elsewhere could not reach
/// `claimedKeys` or `claim`.
extension OfflineTileDownloader {
    /// Commits the keys saved since the last batch, and says whether it stuck.
    ///
    /// **The phase is untouched, and that is the invariant surviving the
    /// change.** "A phase saying the map was saved is published after the
    /// claim" used to be a statement about the one claim a run made; there are
    /// now many, and restating it per batch would have each batch announcing
    /// something. It does not: during a run the phase is ``Phase/downloading``,
    /// which promises nothing, and the only promise — ``Phase/finished`` — is
    /// still made once, in `finalize`, after the last claim. What the batches
    /// change is *durability*, not what the hiker is told.
    ///
    /// Partial by construction: a batch lists exact keys, so it can never be
    /// mistaken for the complete record that re-derives the whole grid. The
    /// complete one, when the run earns it, replaces the partials through
    /// ``Hike/mergeOfflineDownload(_:)``.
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

    /// One tile, fetched straight into durable storage. `nonisolated static`
    /// because it is the body of a task-group child: it runs off the main
    /// actor, and taking everything it needs as parameters is what keeps it
    /// from capturing the observable downloader along with them.
    nonisolated private static func save(
        _ tile: Tile,
        from source: ActiveTileSource,
        through gate: TileLoadGate,
        using saveTile: @Sendable (String, URL) async -> Bool
    ) async -> SaveResult {
        let key = tile.cacheKey(providerID: source.providerID)
        guard let url = tile.url(from: source.urlTemplate) else { return SaveResult(key: key, saved: false) }
        // Shared with the map's own tile loads, at `.background`: nobody minds
        // a download taking a minute longer, and everybody minds the map
        // stalling while it runs. A download stopped while this tile waits
        // behind the map takes it out of the queue, holding no slot, rather
        // than leaving it there until the map lets one go (#1705).
        do {
            try await gate.acquire(.background)
        } catch {
            return SaveResult(key: key, saved: false)
        }
        // Re-checked on the far side of the gate, because a download stopped
        // just as a slot was handed to this tile still comes through holding
        // it, and must not put the request on the wire.
        var saved = false
        if !Task.isCancelled {
            // Durably, not through `loadTile`: the point of a download is that
            // the tiles are still there when the user is out of signal, which
            // rules out the OS-reclaimable cache.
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

// An extension rather than more of the class above, which is at its
// `type_body_length` limit — the same way out `OpenHikesView` takes, and in
// the same file so these stay beside the run they bracket. Same-file
// extensions reach the type's `private` members, so nothing had to be opened
// up to move them here.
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
        // Forgotten, not undone. The batches this run already committed stay
        // committed — those tiles are on disk and a later run should not pay
        // for them twice — but this downloader is no longer mid-run, so the
        // next `start()` is told afresh what the hike already has.
        resumedKeys = []
        claimedKeys = []
        // Given back here as well as in the task's tail: a cancelled task's
        // tail is not guaranteed to run promptly and the system is counting.
        // Both paths are idempotent.
        releaseBackgroundTime(backgroundTimeGrant)
        finishPlanning()
    }

    /// Asks the system not to suspend this run, remembers the grant, and
    /// hands it to the run so the run can give back exactly its own.
    ///
    /// A refusal is not a failure: background execution can be unavailable,
    /// and the download then behaves exactly as it did before this existed —
    /// it stalls on lock and resumes on return. Nothing is reported, because
    /// there is nothing the hiker could do about it.
    private func reserveBackgroundTime() -> BackgroundTimeGrant? {
        // A run already holding one is a run being restarted. Give the old
        // grant back first rather than leaking it: the system counts them,
        // and an unreturned task is charged against the app either way.
        releaseBackgroundTime(backgroundTimeGrant)
        let owner = UUID()
        guard let token = backgroundTime.begin({ [weak self] in
            // The system is about to reclaim the time. Stopping is not
            // optional here — an app still running when the grant expires is
            // killed rather than suspended. Cancelling loses this run no
            // more than a kill would — its claimed batches stay either way —
            // and keeps the rest of the app alive. An ended grant's late
            // callback must leave both the space prompt and a confirmed run
            // alone, although they share its plan's generation.
            guard let self, backgroundTimeGrant?.owner == owner else { return }
            cancel()
        }) else { return nil }
        let grant = BackgroundTimeGrant(owner: owner, token: token)
        backgroundTimeGrant = grant
        return grant
    }

    /// Gives `grant` back, once, and only while it is still the one held.
    ///
    /// Idempotent by clearing the grant before spending its token, which is
    /// what lets both the task's tail and ``cancel()`` call it without the
    /// second one ending a task the system has already reclaimed. The owner also
    /// distinguishes reservations if the system reuses an ended token, so a
    /// superseded run's tail cannot release its successor's time (#876).
    private func releaseBackgroundTime(_ grant: BackgroundTimeGrant?) {
        guard let grant, grant == backgroundTimeGrant else { return }
        backgroundTimeGrant = nil
        backgroundTime.end(grant.token)
    }
}
