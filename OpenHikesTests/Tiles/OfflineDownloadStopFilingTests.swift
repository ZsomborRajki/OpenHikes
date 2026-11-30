//
//  OfflineDownloadStopFilingTests.swift
//  OpenHikesTests
//
//  A tile a download has already put on the wire when it is stopped. The
//  cache's fetch is shared with the map and runs in a task of its own, so the
//  download's cancellation never reaches it and the response still arrives.
//  What the stopped download must not do is file it: no claim will ever name
//  that tile, and in the durable tier it counts against a licensed provider's
//  ceiling until a trim over that ceiling happens to find it (#1825).
//
//  Driven end to end, through a real `TileCache` in a sandbox and the
//  scripted `URLProtocol`, because the bug lived in the hand-off between the
//  two: the downloader checked for cancellation before the request, and the
//  cache never checked after it.
//
//  `.serialized` for the reason `TileTransportTests` is: `StubTileProtocol`'s
//  script is process-wide.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@Suite("A stopped download files nothing", .serialized)
struct OfflineDownloadStopFilingTests {
    /// Stadia, because it is a provider whose terms permit a bulk download
    /// and whose durable bytes are capped and counted. The host is never
    /// reached: every request is answered by `StubTileProtocol`.
    private static let source = ActiveTileSource(
        providerID: TileProvider.stadiaOutdoors.id,
        urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
        maximumZ: 12
    )

    /// The cache key of the tile a request asked for, read back out of the
    /// template's `{z}/{x}/{y}.png`.
    private static func key(for url: URL) -> String? {
        let parts = Array(url.deletingPathExtension().pathComponents.suffix(3))
        guard parts.count == 3, let z = Int(parts[0]), let x = Int(parts[1]), let y = Int(parts[2]) else {
            return nil
        }
        return OfflineTileDownloader.Tile(z: z, x: x, y: y).cacheKey(providerID: source.providerID)
    }

    /// What a full walk of the durable directory says Stadia holds.
    private static func measuredBytes(_ cache: TileCache) async -> Int64? {
        let providerID = source.providerID
        return await offMain {
            cache.invalidateDurableMeasurements()
            return cache.durableSpace(forProviderID: providerID)?.used
        }
    }

    /// The running total the ceiling is enforced against, read without
    /// measuring, so a reservation the stopped download made is not papered
    /// over by a fresh walk.
    private static func maintainedBytes(_ cache: TileCache) -> Int64 {
        cache.durableQuotaBytes.withLock { $0[DurableTileQuota.stadia.id] } ?? 0
    }

    @Test("a tile on the wire when the download stops is not filed", .timeLimit(.minutes(1)))
    func stoppedDownloadDoesNotFileItsInFlightTile() async {
        StubTileProtocol.reset()
        defer { StubTileProtocol.reset() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let sandbox = TileSandbox(sessionConfiguration: StubTileProtocol.sessionConfiguration())
        let cache = sandbox.cache
        let before = await Self.measuredBytes(cache)
        let maintainedBefore = Self.maintainedBytes(cache)

        // A gate of one, so exactly one tile is on the wire when the stop
        // lands and the rest are still queued behind it.
        let downloader = OfflineTileDownloader(
            gate: TileLoadGate(totalBudget: 1, backgroundBudget: 1),
            isOnline: { true },
            quota: .unlimited,
            registry: OfflineDownloadRegistry(),
            durableKeys: { keys throws(CancellationError) in try await cache.durableKeys(among: keys) },
            saveTile: { key, url in await cache.saveTileDurably(forKey: key, url: url) }
        )

        downloader.start(route: Fixture.ridgeRoute, source: Self.source, claim: Fixture.unrecordedClaim)
        await StubTileProtocol.waitForRequest()
        downloader.cancel()
        StubTileProtocol.releaseResponses()
        // The run's task group awaits its children, and each child awaits the
        // shared fetch, so once this returns the response has been delivered
        // and whatever was going to be filed has been.
        await downloader.waitForCurrentRun()

        let requested = StubTileProtocol.requests.compactMap { $0.url.flatMap(Self.key(for:)) }
        #expect(requested.count == 1, "precondition: one tile was on the wire when the download stopped")
        #expect(
            !requested.contains(where: sandbox.isSaved),
            "a stopped download must not file the tile that arrived after it stopped"
        )
        #expect(
            Self.maintainedBytes(cache) == maintainedBefore,
            "and the total Stadia's ceiling is held to did not grow"
        )
        #expect(await Self.measuredBytes(cache) == before, "nor does a walk of its durable store find more than before")
        #expect(downloader.phase == .idle)
    }

    /// Saves one tile off the main thread, inside the calling task, so that
    /// cancelling the task that awaits this cancels the save.
    @concurrent
    private static func save(_ cache: TileCache, key: String, url: URL) async -> Bool {
        await cache.saveTileDurably(forKey: key, url: url)
    }

    @Test("a save stopped while it waits for the cache's file lock files nothing", .timeLimit(.minutes(1)))
    func saveStoppedWhileWaitingForTheFileLockFilesNothing() async throws {
        StubTileProtocol.reset()
        defer { StubTileProtocol.reset() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let sandbox = TileSandbox(sessionConfiguration: StubTileProtocol.sessionConfiguration())
        let cache = sandbox.cache
        _ = await Self.measuredBytes(cache)
        let maintainedBefore = Self.maintainedBytes(cache)
        let key = OfflineTileDownloader.Tile(z: 12, x: 2200, y: 1400).cacheKey(providerID: Self.source.providerID)
        let url = try #require(URL(string: "https://tiles.example.invalid/12/2200/1400.png"))

        let save = Task { await Self.save(cache, key: key, url: url) }
        await StubTileProtocol.waitForRequest()

        // Another writer, or a trim, holds the file lock across its file
        // operations. Taken once the fetch is on the wire, so the save's own
        // mutation token was read before it.
        let held = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        Thread {
            cache.mutationVersions.withLock { _ in
                held.signal()
                release.wait()
            }
        }.start()
        await offMain { held.wait() }

        // The response lands and the save reserves its bytes, which it does
        // only after the cancellation check that follows the fetch, so from
        // here a stop can only be seen under the lock.
        StubTileProtocol.releaseResponses()
        await settleDelegateHop(until: "the save reserved its bytes and is waiting for the lock") {
            Self.maintainedBytes(cache) > maintainedBefore
        }
        save.cancel()
        release.signal()
        let stored = await save.value

        #expect(!stored, "a save stopped while it waited for the lock reports nothing filed")
        #expect(!sandbox.isSaved(key), "and files nothing")
        #expect(Self.maintainedBytes(cache) == maintainedBefore, "and gives back the bytes it reserved")
    }
}
