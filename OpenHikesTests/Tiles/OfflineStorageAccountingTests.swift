//
//  OfflineStorageAccountingTests.swift
//  OpenHikesTests
//
//  A hike's sheet sums the tiles its manifest claims, and Settings the tiles on
//  disk. Every tile MapKit draws is written to disk, claimed or not, so
//  Settings reports two numbers: coverage, which has to equal what the hikes'
//  sheets add up to and to survive a cache clear, and residue, which nobody
//  chose to keep.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Storage accounting")
struct StorageAccountingTests {
    let sandbox = TileSandbox()
    let context: ModelContext

    var store: AutoSaveTileStore { sandbox.store }

    init() throws {
        context = try Fixture.modelContext()
    }

    func makeController() -> AutoSaveController {
        AutoSaveController(store: sandbox.store, drainInterval: nil)
    }

    // MARK: - Harness

    func key(_ z: Int, _ x: Int, _ y: Int) -> String {
        "\(z)/\(x)/\(y)@2.0"
    }

    /// Tile indices for a point on (or offset from) the fixture trail.
    func tile(northMeters: Double = 0, z: Int = 16) -> (z: Int, x: Int, y: Int) {
        let anchor = Fixture.coordinates(Fixture.ridgeRoute)[2]
        let latitude = anchor.latitude + northMeters / 111_320
        return (z, SlippyTileMath.tileX(anchor.longitude, z: z), SlippyTileMath.tileY(latitude, z: z))
    }

    /// The tile-thread path: a drawn tile's bytes are in the browsing cache, and
    /// `considerPersisting` moves them if the hike wants them.
    func persist(key: String, tile: (z: Int, x: Int, y: Int)) async throws {
        try sandbox.browse(key: key)
        let autoSaveStore = store
        await offMain { autoSaveStore.considerPersisting(key: key, z: tile.z, x: tile.x, y: tile.y) }
    }

    func bytes(_ keys: [String]) async throws -> Int64 {
        let cache = sandbox.cache
        return try await offMain { try cache.bytes(forKeys: keys) }
    }

    /// What the hike sheets add up to.
    func claimedKeys(of hikes: Hike...) throws -> Set<String> {
        try Set(hikes.flatMap { try $0.claimedTileKeys() })
    }

    /// The two numbers Settings shows.
    func diskUsage(claimedBy keys: Set<String>) async -> TileCache.DiskUsage {
        let cache = sandbox.cache
        return await offMain { cache.diskUsage(claimedBy: keys) }
    }

    /// The Clear Map Cache button.
    func clearMapCache(claimedBy keys: Set<String>) async {
        let cache = sandbox.cache
        await offMain { cache.removeTiles(unclaimedBy: keys) }
    }

    /// "Delete All Saved Tiles" in Settings.
    func removeAllTiles() async {
        let cache = sandbox.cache
        await offMain { cache.removeAllTiles() }
    }

    /// The launch-time sweeps, run on demand.
    func trim(claimedBy keys: Set<String>, limit: Int64) async -> Int64 {
        let cache = sandbox.cache
        return await offMain { cache.trimCache(claimedBy: keys, limit: limit) }
    }

    func removeExpiredTiles() async -> Int {
        let cache = sandbox.cache
        return await offMain { cache.removeExpiredTiles() }
    }

    func promoteCachedTile(forKey key: String) async -> Bool {
        let cache = sandbox.cache
        return await offMain { cache.promoteCachedTile(forKey: key) }
    }

    /// Spends the plan by hand, because this suite measures which tiles a plan
    /// frees. ``HikeDeletion``'s order around the save is checked in
    /// `HikeDeletionTests`.
    func deleteHike(_ hike: Hike, using controller: AutoSaveController, survivors: [Hike] = []) async throws {
        _ = controller.standDown(for: hike)
        let deletionPlan = try #require(StoredTileDeletionPlan(removing: hike, among: [hike] + survivors))
        await deletionPlan.removeExclusiveTiles(from: sandbox.cache)
        context.delete(hike)
    }

    /// The Delete button in `HikeDetailView`. It calls ``StoredTileDeletion``'s
    /// own sequence, so that this suite cannot drift from the order the app
    /// deletes in.
    func clearStoredTiles(
        for hike: Hike,
        among hikes: [Hike],
        using controller: AutoSaveController
    ) async {
        let outcome = StoredTileDeletion.delete(
            storedTilesOf: hike,
            autoSave: controller,
            fetchingHikes: { hikes }
        )
        guard case let .committed(deletionPlan) = outcome else {
            Issue.record("the deletion was refused")
            return
        }
        await deletionPlan.removeExclusiveTiles(from: sandbox.cache)
    }

    // MARK: - Coverage versus cache

    @Test("a tile saved for a hike is counted as coverage by that hike and by Settings")
    func savedTilesAreCountedByBoth() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 1, 1)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()

        let claimed = try claimedKeys(of: hike)
        #expect(claimed.contains(saved))

        let hikeBytes = try await bytes(Array(claimed))
        #expect(hikeBytes > 0, "the hike sheet should report the tile it just saved")

        let usage = await diskUsage(claimedBy: claimed)
        #expect(usage.claimed == hikeBytes, "and Settings should report the same bytes back")
    }

    @Test("browsing residue is reported as cache, not as offline coverage")
    func browsedTilesAreReportedAsCache() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 2, 2)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()

        // A tile far off the trail: drawn and cached, never claimed.
        let browsed = key(16, 92, 92)
        try sandbox.browse(key: browsed)

        let claimed = try claimedKeys(of: hike)
        #expect(!claimed.contains(browsed), "auto-save rightly declines a tile this far off the trail")

        let claimedBytes = try await bytes(Array(claimed))
        #expect(claimedBytes > 0, "precondition: the hike did save something")

        let usage = await diskUsage(claimedBy: claimed)
        #expect(usage.claimed == claimedBytes, "the coverage number is exactly what the hikes claim")
        #expect(
            usage.unclaimed >= TileStore.tileByteCount,
            "and the browsed tile is counted in the cache number instead"
        )
    }

    /// The split can't be made on storage tier: a claimed tile whose durable
    /// copy has gone, as after a restore without its files, sits in the
    /// browsing tier once it is drawn again.
    @Test("a claimed tile in the cache tier still counts as coverage")
    func claimedCacheTierTilesAreCoverage() async throws {
        let saved = key(16, 15, 15)
        let hike = Fixture.hike(in: context) { $0.autoSavedTileKeys = [saved] }
        let claimed = try claimedKeys(of: hike)
        try sandbox.browse(key: saved)

        let usage = await diskUsage(claimedBy: claimed)
        #expect(usage.claimed >= TileStore.tileByteCount, "the tile is coverage wherever it sits")

        await clearMapCache(claimedBy: claimed)
        #expect(try await bytes([saved]) > 0, "and a cache clear must not touch it")
    }

    // MARK: - Where auto-save puts its tiles

    /// A copy would bill the hike for two of one tile, and a re-encode loses
    /// detail or, as measured on real tiles, takes *more* space than the PNG it
    /// started from.
    @Test("auto-saving a tile moves it, byte for byte")
    func autoSaveMovesTheBrowsedCopy() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        // Drawn first, which is the only way auto-save ever sees a tile.
        let saved = key(16, 3, 3)
        try sandbox.browse(key: saved)
        #expect(try await bytes([saved]) == TileStore.tileByteCount, "precondition: drawing it cached it")

        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()

        #expect(!sandbox.isBrowsed(saved), "the cached copy is gone, not duplicated")
        #expect(sandbox.isSaved(saved), "and it is what's now kept for offline use")
        #expect(
            try await bytes([saved]) == TileStore.tileByteCount,
            "the same bytes, moved — no re-encode, so no size or quality change"
        )
        #expect(
            try Data(contentsOf: sandbox.savedFile(for: saved)) == TileStore.tileData,
            "and byte-identical to what the tile server sent"
        )
    }

    @Test("a saved tile is still served once its browsed copy is gone")
    func durableCopyServesTheTile() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 11, 11)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()

        // An unreachable URL, so only a hit in durable storage can answer this.
        let url = try #require(URL(string: "https://tile.invalid/never-fetched.png"))
        #expect(await sandbox.cache.loadTile(forKey: saved, url: url) != nil)
    }

    // MARK: - Deleting the hike leaves data behind

    @Test("deleting a hike frees the tiles it saved")
    func deletingFreesClaimedTiles() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 4, 4)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()
        #expect(try await bytes([saved]) > 0, "precondition: the tile is on disk")

        try await deleteHike(hike, using: controller)
        #expect(try await bytes([saved]) == 0)
    }

    @Test("deleting the only hike leaves no coverage, only clearable cache")
    func deletingTheOnlyHikeLeavesOnlyCache() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 5, 5)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()

        let browsed = key(16, 93, 93)
        try sandbox.browse(key: browsed)

        try await deleteHike(hike, using: controller)

        // What Settings computes with no hikes left to claim anything.
        let usage = await diskUsage(claimedBy: [])
        #expect(usage.claimed == 0, "nothing is being kept for offline use any more")
        #expect(try await bytes([saved]) == 0, "the hike's own tiles went with it")
        #expect(try await bytes([browsed]) == TileStore.tileByteCount, "its browsing residue is cache now")
    }

    @Test("clearing the map cache frees the residue and keeps the coverage")
    func clearingTheCacheKeepsCoverage() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 12, 12)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()

        let browsed = key(16, 94, 94)
        try sandbox.browse(key: browsed)

        let claimed = try claimedKeys(of: hike)
        await clearMapCache(claimedBy: claimed)

        #expect(try await bytes([saved]) > 0, "the hike's offline map survives")
        #expect(sandbox.isSaved(saved))
        #expect(try await bytes([browsed]) == 0, "the browsing residue does not")
        #expect(!sandbox.isBrowsed(browsed))

        let usage = await diskUsage(claimedBy: claimed)
        #expect(usage.claimed == (try await bytes(Array(claimed))), "and its coverage is still counted as coverage")
    }

}
