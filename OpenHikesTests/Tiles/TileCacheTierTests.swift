//
//  TileCacheTierTests.swift
//  OpenHikesTests
//
//  One key, at most one file. `TileCache` keeps a tile under the same name in
//  two directories, `OSMTiles` (browsing, reclaimable by the system) and
//  `OSMTilesSaved` (offline coverage), and its two writers, `loadTile` and
//  `promoteCachedTile`, file into different ones.
//

import Foundation
@testable import OpenHikes
import Testing

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@Suite("Tile cache tiers")
struct TileCacheTierTests {
    /// Its own directories: these tests delete across both tiers.
    private let sandbox = TileSandbox()

    private func makeKey(_ suffix: String = UUID().uuidString) -> String {
        "tiertest-\(suffix)/12/2200/1400@2.0"
    }

    /// As an older build could leave them.
    private func writeBothTiers(_ key: String) throws {
        try sandbox.browse(key: key)
        try sandbox.save(key: key)
    }

    private func promoteCachedTile(forKey key: String) async -> Bool {
        let cache = sandbox.cache
        return await offMain { cache.promoteCachedTile(forKey: key) }
    }

    private func bytes(forKeys keys: [String]) async throws -> Int64 {
        let cache = sandbox.cache
        return try await offMain { try cache.bytes(forKeys: keys) }
    }

    private func diskUsage(claimedBy keys: Set<String>) async -> TileCache.DiskUsage {
        let cache = sandbox.cache
        return await offMain { cache.diskUsage(claimedBy: keys) }
    }

    private func removeExpiredTiles() async -> Int {
        let cache = sandbox.cache
        return await offMain { cache.removeExpiredTiles() }
    }

    private func trimCache(claimedBy keys: Set<String>, limit: Int64) async -> Int64 {
        let cache = sandbox.cache
        return await offMain { cache.trimCache(claimedBy: keys, limit: limit) }
    }

    @Test("tile requests bypass Foundation's URL cache")
    func tileSessionDisablesURLCache() {
        let injected = URLSessionConfiguration.default
        injected.urlCache = .shared

        let configured = TileCache.tileSessionConfiguration(from: injected)

        #expect(configured.urlCache == nil)
        #expect(
            configured.requestCachePolicy
                == .reloadIgnoringLocalCacheData
        )
    }

    @Test("promoting a tile that's already saved reclaims the redundant copy")
    func promotionReclaimsTheEphemeralDuplicate() async throws {
        let key = makeKey()
        try writeBothTiers(key)

        let promoted = await promoteCachedTile(forKey: key)
        #expect(promoted, "precondition: the tile counts as durably saved")
        #expect(sandbox.isSaved(key))
        #expect(!sandbox.isBrowsed(key), "one tile should not sit in two directories")
    }

    /// Of two threads promoting the same tile, the loser can arrive between the
    /// two tier checks: no durable copy yet, and the cached one already moved.
    /// Told "not saved", ``AutoSaveTileStore`` hands back a claim whose bytes
    /// are on disk. The closure stands that race up on every run.
    @Test("a promotion overtaken mid-check still reports the tile saved")
    func promotionOvertakenByAnotherWriterReportsSaved() async throws {
        let key = makeKey()
        try sandbox.browse(key: key)
        let tiles = sandbox

        let promoted = await offMain {
            tiles.cache.promoteCachedTile(forKey: key) {
                // What the winning writer's move leaves behind.
                try? tiles.save(key: key)
                try? FileManager.default.removeItem(at: tiles.browsedFile(for: key))
            }
        }

        #expect(promoted, "the tile is durably stored, whichever call moved it")
        #expect(sandbox.isSaved(key))
        #expect(!sandbox.isBrowsed(key))
    }

    @Test("a duplicated tile isn't reported as twice the coverage")
    func bytesDoesNotDoubleCountAcrossTiers() async throws {
        let key = makeKey()
        try writeBothTiers(key)

        let measured = try await bytes(forKeys: [key])
        #expect(measured == TileStore.tileByteCount)
    }

    @Test("a duplicated tile is measured once by Settings")
    func diskUsageDoesNotDoubleCountAcrossTiers() async throws {
        let key = makeKey()
        try writeBothTiers(key)

        let claimed = await diskUsage(claimedBy: [key])
        #expect(claimed.claimed == TileStore.tileByteCount, "counted once as coverage")

        let unclaimed = await diskUsage(claimedBy: [])
        #expect(
            unclaimed.unclaimed >= TileStore.tileByteCount,
            "and once as cache when nothing claims it"
        )
        #expect(
            unclaimed.unclaimed - (await diskUsage(claimedBy: [key])).unclaimed
                == TileStore.tileByteCount,
            "the key accounts for exactly one tile's worth either way"
        )
    }

    /// Refetched into the browsing tier, a tile the manifest claims would be
    /// where the system can reclaim it.
    @Test("refetching an expired tile keeps it in the tier it was in")
    func refetchPreservesTheDurableTier() async throws {
        let key = makeKey()

        // Durably saved, then aged past the seven-day TTL.
        try writeBothTiers(key)
        try? FileManager.default.removeItem(at: sandbox.browsedFile(for: key))
        try sandbox.age(key: key, byDays: 8)

        let url = try #require(URL(string: "https://tile.invalid/never-fetched.png"))
        _ = await sandbox.cache.loadTile(forKey: key, url: url)

        // The fetch fails (unreachable), so what this holds is that nothing was
        // written to the browsing tier in the expired tile's place.
        #expect(!sandbox.isBrowsed(key), "an expired durable tile must not reappear as cache")
    }

    @Test("launch housekeeping reclaims duplicates left by earlier builds")
    func expiryPassReclaimsDuplicates() async throws {
        let key = makeKey()
        try writeBothTiers(key)

        let removed = await removeExpiredTiles()
        #expect(removed >= 1)
        #expect(sandbox.isSaved(key), "the durable copy is the one that's kept")
        #expect(!sandbox.isBrowsed(key))
    }

    /// The tiles in memory at launch are the ones on screen, and
    /// `memoryImage(forKey:)` rejects the expired ones on read.
    @Test("launch housekeeping doesn't evict tiles that haven't expired")
    func expiryPassKeepsFreshMemoryTiles() async throws {
        let key = makeKey()
        try sandbox.browse(key: key)

        // A disk read is what fills the memory tier; no network is involved.
        let loaded = await sandbox.cache.loadTile(forKey: key, url: URL(string: "http://127.0.0.1:9/x.png")!)
        try #require(loaded != nil, "precondition: the tile is cached in memory")
        try #require(sandbox.cache.memoryImage(forKey: key) != nil)

        let removed = await removeExpiredTiles()
        #expect(removed == 0, "the tile is fresh, so nothing should have been deleted from disk")
        #expect(sandbox.isBrowsed(key), "and it's still on disk")
        #expect(
            sandbox.cache.memoryImage(forKey: key) != nil,
            "a fresh tile shouldn't have to be read back off disk because an unrelated one expired"
        )
    }

    @Test("cache maintenance stays off the physical main thread")
    @MainActor
    func maintenanceRunsOffMain() async {
        let ranOffMain = await TileCache.performMaintenance {
            !Thread.isMainThread
        }
        #expect(ranOffMain)
    }

    /// Under its limit a trim returns before it touches anything, so a second,
    /// unclaimed tile puts this one over.
    @Test("a cache trim doesn't evict tiles it decided to keep")
    func trimKeepsFreshMemoryTiles() async throws {
        let kept = makeKey()
        let residue = makeKey()
        try sandbox.browse(key: kept)
        try sandbox.browse(key: residue)

        let loaded = await sandbox.cache.loadTile(forKey: kept, url: URL(string: "http://127.0.0.1:9/x.png")!)
        try #require(loaded != nil, "precondition: the tile is cached in memory")

        // Claimed, so the trim can't delete it however far over the limit we are.
        let freed = await trimCache(claimedBy: [kept], limit: 0)
        #expect(
            freed == TileStore.tileByteCount,
            "the unclaimed tile is the only one the trim may count, so it is the whole reclaim"
        )
        #expect(!sandbox.isBrowsed(residue), "precondition: the trim really did delete something")
        #expect(sandbox.isBrowsed(kept), "precondition: a claimed tile survives the trim")
        #expect(
            sandbox.cache.memoryImage(forKey: kept) != nil,
            "a tile the trim kept on disk shouldn't be dropped from memory by it"
        )
    }

    /// Nothing but the claim set tells saved coverage from browsing residue,
    /// which is why `OpenHikesModel.trimTileCache(_:limit:fetchingHikes:)` returns without trimming
    /// when the hikes could not be fetched.
    @Test("an empty claim set deletes saved offline tiles, not just residue")
    func trimWithNoClaimsEvictsDurableTiles() async throws {
        let saved = makeKey()
        try sandbox.save(key: saved)
        try #require(sandbox.isSaved(saved), "precondition: the tile is durably saved")

        let freed = await trimCache(claimedBy: [], limit: 0)

        #expect(freed >= TileStore.tileByteCount)
        #expect(
            !sandbox.isSaved(saved),
            "an unclaimed durable tile is evicted, so an empty claim set is destructive"
        )
    }

    @Test("launch housekeeping still drops tiles that have expired")
    func expiryPassRemovesStaleTiles() async throws {
        let key = makeKey()
        try sandbox.browse(key: key)
        try sandbox.age(key: key, byDays: 8)

        let removed = await removeExpiredTiles()
        #expect(removed >= 1)
        #expect(!sandbox.isBrowsed(key))
        #expect(sandbox.cache.memoryImage(forKey: key) == nil)
    }

    // MARK: - What the memory tier is bounded by

    @Test("a tile is charged what its decoded bitmap costs, not what its file does")
    func tileCostIsTheDecodedSize() throws {
        let image = try #require(Fixture.fullSizeTileImage(scale: 2))
        let cost = TileCache.decodedByteCost(of: image)

        // 256 pt at @2x is 512×512 pixels, four bytes each. `bytesPerRow` may
        // be padded for alignment, so this is a floor.
        let pixels = 512 * 512
        #expect(cost >= pixels * 4)
        #expect(cost < pixels * 8, "and not wildly more than the pixels justify")
        #expect(
            cost > TileStore.tileData.count * 10,
            "the decoded cost dwarfs the file — which is why the file size was never the thing to bound"
        )
    }

    /// A cost of zero is free to `NSCache`, and exempt from the limit.
    @Test("an image with no bitmap to measure still costs something")
    func unmeasurableImagesAreStillCharged() {
        #if canImport(UIKit)
        let blank = UIImage()
        #elseif canImport(AppKit)
        let blank = NSImage(size: .zero)
        #endif
        #expect(TileCache.decodedByteCost(of: blank) >= 1)
    }

    @Test("the memory tier is bounded in bytes, and that's the bound that binds")
    func memoryTierIsBoundedInBytes() throws {
        let limits = sandbox.cache.memoryLimits
        #expect(limits.bytes == TileCache.memoryByteLimit)

        let tileCost = TileCache.decodedByteCost(of: try #require(Fixture.fullSizeTileImage(scale: 3)))
        #expect(
            limits.count * tileCost > limits.bytes,
            "the count limit alone would allow \(limits.count * tileCost / (1024 * 1024)) MB of tiles"
        )
    }

    /// The launch sweep leaves the memory tier alone, so this check is all that
    /// keeps an expired tile off the screen. By a reference date, because a
    /// memory entry's age is when it was cached, not the file's.
    @Test("an expired tile is never served from memory")
    func memoryLookupRejectsExpiredTiles() async throws {
        let key = makeKey()
        try sandbox.browse(key: key)

        let loaded = await sandbox.cache.loadTile(forKey: key, url: URL(string: "http://127.0.0.1:9/x.png")!)
        try #require(loaded != nil, "precondition: the tile is cached in memory")

        let pastTTL = Date(timeIntervalSinceNow: TileCache.tileExpirationInterval + 60)
        #expect(sandbox.cache.memoryImage(forKey: key, referenceDate: pastTTL) == nil)
        #expect(
            sandbox.cache.memoryImage(forKey: key) == nil,
            "and the lookup evicts it, rather than only declining to return it"
        )
    }
}
