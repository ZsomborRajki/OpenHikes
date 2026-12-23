//
//  OfflineDownloadResumeTests.swift
//  OpenHikesTests
//
//  What a bulk download keeps when it does not get to the end, and what a
//  second attempt then has to pay for.
//
//  `OfflineDownloadClaimTests` owns the claim a *finished* run makes. This
//  suite owns the half the old design had no answer for: a run's tiles were
//  claimed once, at the end, so a process evicted at 90% of four thousand
//  tiles kept none of them — the next launch trim deletes every durable tile
//  no hike claims — and the restart re-fetched every one against a provider
//  whose terms this app is careful about.
//
//  **A killed process cannot be induced from a suite**, so what stands in for
//  it is `cancel()`: both leave a run that never reached `finalize`, and the
//  question either way is what is in the store at that moment. The difference
//  between them is only that a cancel runs code afterwards and a kill does
//  not, and the assertion here is about what was already committed before
//  either.
//
//  A resumed run skips a claimed tile only once it finds the file, so the
//  runs here save into a `TileSandbox` of their own and resume against it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("A download that does not finish")
struct OfflineDownloadResumeTests {
    /// Stadia for its download policy — the one provider whose terms permit a
    /// bulk run — with a template pointing nowhere, since every save is
    /// injected.
    ///
    /// The depth sets the size of the plan, and the plan has to outlast every
    /// stall a test below sets up: the longest lets three batches land, so a
    /// plan no bigger than that is a run that can finish on its own before the
    /// test cancels it. It also has to comfortably exceed
    /// ``OfflineTileDownloader/claimBatchSize``, which is what makes a batch
    /// fire at all. Zoom 16 over this route plans fewer tiles than the longest
    /// stall; see `stoppedRun`.
    private static let source = ActiveTileSource(
        providerID: TileProvider.stadiaOutdoors.id,
        urlTemplate: "https://example.invalid/{z}/{x}/{y}.png",
        maximumZ: 18
    )

    /// Small enough that a fixture route's plan holds several batches. The
    /// shipped number is `OfflineTileDownloader.defaultClaimBatchSize`; what
    /// is being asserted here is the *rule*, and the rule does not depend on
    /// where the threshold sits.
    private static let batchSize = 5

    /// This test's durable tier: where its runs' saves land, and what a
    /// resumed run checks before it skips a claimed tile, as the app's saves
    /// land in `TileCache.shared` and its resume checks there.
    private let disk = TileSandbox()

    /// A downloader over ``disk``. `saveTile` decides whether a tile is
    /// saved, and one it saves is then on the disk, so a resumed run finds
    /// what the run before it claimed.
    private func downloader(
        saveTile: @escaping @Sendable (String, URL) async -> Bool
    ) -> OfflineTileDownloader {
        OfflineTileDownloader(
            isOnline: { true },
            registry: OfflineDownloadRegistry(),
            claimBatchSize: Self.batchSize,
            durableKeys: { [disk] keys throws(CancellationError) in try await disk.cache.durableKeys(among: keys) },
            saveTile: { [disk] key, url in
                guard await saveTile(key, url) else { return false }
                do {
                    try disk.save(key: key)
                    return true
                } catch {
                    return false
                }
            }
        )
    }

    private func claim(for hike: Hike) -> OfflineTileDownloader.Claim {
        { record in try OfflineDownloadClaim.commit(record, for: hike) }
    }

    /// Counts the tile requests a run actually put on the wire, which is what
    /// "does not pay for them twice" means in the only terms the provider
    /// cares about.
    private actor Counter {
        private(set) var value = 0

        func increment() { value += 1 }
    }

    /// Waits for the run's batch claims without polling.
    ///
    /// Continuation-based for the same reason
    /// ``OfflineTileDownloader/waitForPlanning()`` is: this is awaited from the
    /// main actor, which is exactly where a `Task.yield()` spin would compete
    /// with the run it is waiting for — and re-opening the store on each turn
    /// of such a loop would compete with it a great deal harder.
    @MainActor
    private final class BatchSignal {
        private var waiter: CheckedContinuation<Void, Never>?
        private(set) var claims: [OfflineDownloadRecord] = []

        func record(_ record: OfflineDownloadRecord) {
            claims.append(record)
            waiter?.resume()
            waiter = nil
        }

        /// Returns once `count` claims have been made, immediately if they
        /// already have.
        func claims(atLeast count: Int) async {
            while claims.count < count {
                await withCheckedContinuation { continuation in waiter = continuation }
            }
        }
    }

    /// The claim a download is given, with a signal wired through it so the
    /// test can catch the run mid-flight.
    private func claim(
        for hike: Hike,
        signalling signal: BatchSignal
    ) -> OfflineTileDownloader.Claim {
        { record in
            try OfflineDownloadClaim.commit(record, for: hike)
            signal.record(record)
        }
    }

    // MARK: What a run that never finished keeps

    /// **The one the issue was filed about.** Before this, the store held
    /// nothing at this moment and every tile already on disk was a trim away
    /// from being deleted.
    @Test("tiles already fetched are claimed before the run ends")
    func partialCoverageIsCommittedMidRun() async throws {
        let sandbox = try StoreSandbox()
        let id = try sandbox.seedHike()
        try await stoppedRun(of: id, in: sandbox)

        let claimed = try sandbox.committedCoverage(for: id)
        let keys = try #require(claimed.first?.savedTileKeys)
        #expect(!keys.isEmpty, "a run stopped in the middle keeps what it fetched")
        #expect(
            keys.count >= Self.batchSize,
            "at least one whole batch was committed"
        )
    }

    /// The bound on what a kill can cost. A batch is committed every
    /// `claimBatchSize` tiles, so what the run has fetched and not yet claimed
    /// is one batch short of the next commit — and a tile whose save finished
    /// while the run was still busy with an earlier result is on disk without
    /// the run having counted it at all, which is another
    /// ``OfflineTileDownloader/inFlightWindow``. Both are constants: what is
    /// being asserted is that a kill costs a fixed handful, not the whole run.
    @Test("what a stopped run loses is a fixed handful, not the run")
    func lossIsBoundedByOneBatch() async throws {
        let sandbox = try StoreSandbox()
        let id = try sandbox.seedHike()
        // Two batches in, so the third is the one in progress when the run
        // stops — which is the window the bound is about.
        let stopped = try await stoppedRun(of: id, in: sandbox, landing: Self.batchSize * 3, claims: 2)

        let keys = try #require(try sandbox.committedCoverage(for: id).first?.savedTileKeys)
        let unclaimed = stopped.landed - keys.count
        #expect(
            unclaimed < Self.batchSize + OfflineTileDownloader.inFlightWindow,
            "what a stopped run leaves unclaimed does not grow with the run"
        )
    }

    // MARK: What the next attempt pays for

    /// The other half of the fix. Claiming what landed is worth nothing if the
    /// restart fetches it all again anyway, which is what `start(route:source:
    /// claim:)` did — it planned from the route and had no notion of a prior
    /// run.
    @Test("a resumed run fetches only the tiles that are missing")
    func aResumedRunFetchesOnlyTheGap() async throws {
        let sandbox = try StoreSandbox()
        let id = try sandbox.seedHike()

        let stopped = try await stoppedRun(of: id, in: sandbox)
        #expect(!stopped.claimed.isEmpty, "precondition: the first run kept something")

        let requested = Counter()
        let resumed = try await resumedRun(of: id, in: sandbox) { _, _ in
            await requested.increment()
            return true
        }
        // The map is still the whole map, which is what the bar measures.
        #expect(resumed.planned == stopped.planned)

        let fetched = await requested.value
        #expect(
            fetched == stopped.planned - stopped.claimed.count,
            "the second run asks the tile host only for what is missing"
        )
    }

    /// And having filled the gap, the run is complete — so the partial records
    /// are replaced by the compact one that re-derives the grid, rather than
    /// the hike carrying a list of four thousand keys forever.
    @Test("a resumed run that closes the gap commits a complete record")
    func aClosedGapBecomesACompleteRecord() async throws {
        let sandbox = try StoreSandbox()
        let id = try sandbox.seedHike()

        try await stoppedRun(of: id, in: sandbox)
        let resumed = try await resumedRun(of: id, in: sandbox) { _, _ in true }
        #expect(resumed.phase == .finished)

        let claimed = try sandbox.committedCoverage(for: id)
        #expect(claimed.count == 1)
        #expect(
            claimed.first?.savedTileKeys.isEmpty == true,
            "a whole map is re-derived from the route rather than listed"
        )
    }

    // MARK: Which coverage counts as resumable

    /// Tiles are namespaced by provider and a shallower run saved none of the
    /// deeper levels, so neither match alone is the same download.
    @Test("only coverage from the same provider and depth is resumable")
    func resumableKeysMatchProviderAndDepth() {
        let records = [
            OfflineDownloadRecord(
                providerID: Self.source.providerID,
                maxZoom: Self.source.maximumZ,
                savedTileKeys: ["mine-1", "mine-2"]
            ),
            OfflineDownloadRecord(
                providerID: "some.other.provider",
                maxZoom: Self.source.maximumZ,
                savedTileKeys: ["theirs-1"]
            ),
            OfflineDownloadRecord(
                providerID: Self.source.providerID,
                maxZoom: Self.source.maximumZ - 2,
                savedTileKeys: ["shallower-1"]
            ),
        ]

        let resumable = OfflineTileDownloader.resumableKeys(from: records, source: Self.source)

        #expect(resumable == ["mine-1", "mine-2"])
    }

    /// A complete record lists no keys — the grid is re-derived from the route
    /// — so there is nothing here to resume *from*, and re-deriving it would be
    /// the O(tileBudget) trig work this function exists to avoid on the main
    /// actor.
    @Test("a complete record contributes no resumable keys")
    func aCompleteRecordIsNotResumedFrom() {
        let records = [
            OfflineDownloadRecord(
                providerID: Self.source.providerID,
                maxZoom: Self.source.maximumZ
            ),
        ]

        #expect(OfflineTileDownloader.resumableKeys(from: records, source: Self.source).isEmpty)
    }
}

// MARK: - What a resumed run that fails says

// An extension so the suite's body stays inside `type_body_length`.
extension OfflineDownloadResumeTests {
    /// The bar counts the whole map, the tiles a previous run kept included,
    /// so the message a failed resume ends on has to count them too. Measured
    /// against the gap, a map three-quarters on disk said "Saved 500 of
    /// 1,000 tiles".
    @Test("a resumed run that fails reports the figures its bar showed")
    func aFailedResumeCountsTheEarlierTiles() async throws {
        let (completed, total, message) = try await failedResume(landing: Self.batchSize)
        #expect(
            message == String(localized: "Saved \(completed) of \(total) tiles. Try again to finish the download."),
            "the message's counts are the bar's last ones"
        )
    }

    /// And one that fails before its first new tile still has the earlier
    /// run's on disk, so it does not say it saved none.
    @Test("a resumed run that saves nothing new does not say it saved nothing")
    func aResumeThatSavesNothingNewCountsTheEarlierTiles() async throws {
        let (completed, total, message) = try await failedResume(landing: 0)
        #expect(
            message == String(localized: "Saved \(completed) of \(total) tiles. Try again to finish the download.")
        )
    }

    /// Stops a first run after its first batch claim, then resumes it with a
    /// transport that lets `landing` tiles land and fails the rest. Returns
    /// the bar's last figures and the message the resumed run failed with.
    private func failedResume(landing: Int) async throws -> (completed: Int, total: Int, message: String) {
        let sandbox = try StoreSandbox()
        let id = try sandbox.seedHike()

        let stopped = try await stoppedRun(of: id, in: sandbox)
        #expect(!stopped.claimed.isEmpty, "precondition: the first run kept something")

        let saves = SavesThenFails(limit: landing)
        let resumed = try await resumedRun(of: id, in: sandbox) { _, _ in await saves.save() }
        #expect(
            resumed.completed == stopped.claimed.count + landing,
            "precondition: the bar counts the earlier run's tiles and this run's"
        )
        #expect(resumed.total > resumed.completed, "precondition: the resumed run did not finish")
        guard case .failed(let message) = resumed.phase else {
            Issue.record("the resumed run should have failed, not ended \(resumed.phase)")
            return (resumed.completed, resumed.total, "")
        }
        return (resumed.completed, resumed.total, message)
    }
}

// MARK: - The two runs

private extension OfflineDownloadResumeTests {
    /// What a stopped run planned, let land, and claimed.
    struct StoppedRun {
        let planned: Int
        let landed: Int
        let claimed: Set<String>
    }

    /// What a resumed run planned, and where it ended.
    struct ResumedRun {
        let planned: Int
        let completed: Int
        let total: Int
        let phase: OfflineTileDownloader.Phase
    }

    /// Starts a run of the hike `id` that stalls once `landing` tiles have
    /// landed, and stops it once it has made `claims` batch claims.
    @discardableResult func stoppedRun(
        of id: UUID,
        in sandbox: StoreSandbox,
        landing: Int = batchSize * 2,
        claims: Int = 1
    ) async throws -> StoppedRun {
        try await sandbox.withStore { context in
            let started = try Fixture.hike(id, in: context)
            let saves = SavesThenStalls(limit: landing)
            let signal = BatchSignal()
            let downloader = downloader(saveTile: { _, _ in await saves.save() })
            downloader.start(
                route: started.route,
                source: Self.source,
                claim: claim(for: started, signalling: signal)
            )
            await downloader.waitForPlanning()
            let planned = downloader.total
            // The stall has to be reachable. Were fewer tiles planned than the
            // stub lets land, nothing would ever park, and the run could take
            // the last tile and `finalize` before the cancel below arrives — a
            // complete record, empty of keys, which replaces the very batches
            // a test then goes to count.
            #expect(
                planned > landing,
                "precondition: the plan has to outlast the stall, or the run can finish before the cancel"
            )
            // Waits on the effect rather than on a duration: the run has got
            // far enough the moment its batches have been committed.
            await signal.claims(atLeast: claims)
            downloader.cancel()
            await saves.release()
            await downloader.waitForCurrentRun()
            return StoppedRun(
                planned: planned,
                landed: await saves.savedCount,
                claimed: signal.claims.reduce(into: []) { keys, record in keys.formUnion(record.savedTileKeys) }
            )
        }
    }

    /// Runs the download of the hike `id` again to its end, from the tiles an
    /// earlier run claimed.
    func resumedRun(
        of id: UUID,
        in sandbox: StoreSandbox,
        saveTile: @escaping @Sendable (String, URL) async -> Bool
    ) async throws -> ResumedRun {
        try await sandbox.withStore { context in
            let resumed = try Fixture.hike(id, in: context)
            let downloader = downloader(saveTile: saveTile)
            downloader.start(
                route: resumed.route,
                source: Self.source,
                alreadySaved: OfflineTileDownloader.resumableKeys(
                    from: resumed.offlineDownloads,
                    source: Self.source
                ),
                claim: claim(for: resumed)
            )
            await downloader.waitForPlanning()
            let planned = downloader.total
            await downloader.waitForCurrentRun()
            return ResumedRun(
                planned: planned,
                completed: downloader.completed,
                total: downloader.total,
                phase: downloader.phase
            )
        }
    }

    /// Lets a fixed number of tiles land and then blocks until `release()`, so
    /// a run can be caught in the middle rather than raced.
    actor SavesThenStalls {
        private var attempted = 0
        private var landed = 0
        private let limit: Int
        /// **An array, not one continuation.** ``OfflineTileDownloader/
        /// inFlightWindow`` tiles are in the task group at once, so several
        /// reach the stall together — a single stored continuation would be
        /// overwritten by the next arrival and the ones it replaced would
        /// never resume, which hangs `waitForCurrentRun()` rather than failing
        /// anything.
        private var parked: [CheckedContinuation<Void, Never>] = []
        /// **A latch, not a one-off wake-up.** A save that passed the run's
        /// cancellation check just before the cancel can still reach this stub
        /// after `release()` has gone. Parking it then leaves nothing to resume
        /// it, and `waitForCurrentRun()` hangs rather than failing anything.
        private var released = false

        init(limit: Int) { self.limit = limit }

        func save() async -> Bool {
            attempted += 1
            guard attempted <= limit else {
                // Parked until released. The run is cancelled out from under
                // this, which is what a suspended process looks like from
                // inside a tile fetch. The check and the append share one
                // synchronous turn of the actor, so a release cannot fall
                // between them.
                await withCheckedContinuation { continuation in
                    if released {
                        continuation.resume()
                    } else {
                        parked.append(continuation)
                    }
                }
                return false
            }
            landed += 1
            return true
        }

        /// The tiles that actually reached disk — **not** the number of calls.
        /// A parked save writes nothing and returns `false`, so the run is
        /// right never to claim it; counting those attempts as fetched tiles
        /// charges a stopped run for tiles it never got, and how many of them
        /// pile up is down to how the runner happened to schedule the task
        /// group.
        var savedCount: Int { landed }

        func release() {
            released = true
            for continuation in parked { continuation.resume() }
            parked = []
        }
    }

    /// Lets a fixed number of tiles land and fails every one after, as a
    /// connection lost partway through a run does.
    actor SavesThenFails {
        private var attempted = 0
        private let limit: Int

        init(limit: Int) { self.limit = limit }

        func save() -> Bool {
            attempted += 1
            return attempted <= limit
        }
    }
}
