//
//  OfflineStorageAccountingTests+Reclaiming.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension StorageAccountingTests {

    // MARK: - Reclaiming storage from Settings

    /// "Delete All Saved Tiles" reclaims disk. It is not a decision about
    /// whether browsing should save tiles: with the switch off it arms
    /// nothing, and it must leave the selection known, so that the switch
    /// going on a moment later, on the same screen, still has a hike to arm.
    @Test("deleting every saved tile arms nothing while the switch is off, and keeps the selection")
    func deleteAllKeepsTheSwitchAndTheSelection() async {
        nonisolated(unsafe) var isOn = false
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil, isSwitchedOn: { isOn })
        let selected = Fixture.hike(in: context)
        selected.autoSavedTileKeys = [key(16, 30, 30)]
        controller.hikeSelectionChanged(to: selected)

        // `StorageSettings.deleteAllTiles`, minus the SwiftUI.
        controller.beginStorageAction()
        selected.offlineDownloads.removeAll()
        selected.autoSavedTileKeys.removeAll()
        await removeAllTiles()
        controller.endStorageAction()

        #expect(!controller.isSaving(for: selected), "a storage action is not the hiker asking for auto-save")

        isOn = true
        controller.switchDidChange()
        await controller.waitForActivation()
        #expect(controller.isSaving(for: selected), "the switch still finds the hike the map has selected")
    }

    /// The other half: auto-save has to still be *running* for the selected
    /// hike afterwards. Stopping it is how the delete flushes pending keys
    /// safely, so the only question is whether it gets started again.
    @Test("deleting every saved tile leaves the selected hike still saving")
    func deleteAllResumesAutoSave() async throws {
        let controller = makeController()
        let selected = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: selected)
        await controller.waitForActivation()

        let before = key(16, 31, 31)
        try await persist(key: before, tile: tile())

        controller.beginStorageAction()
        selected.offlineDownloads.removeAll()
        selected.autoSavedTileKeys.removeAll()
        await removeAllTiles()
        controller.endStorageAction()
        await controller.waitForActivation()

        // A tile browsed after the delete is saved against the hike again,
        // which only happens if the store still has it active.
        let after = key(16, 32, 32)
        try await persist(key: after, tile: tile())
        controller.flushPendingKeys()

        #expect(selected.autoSavedTileKeys.contains(after), "auto-save picked up where it left off")
        #expect(!selected.autoSavedTileKeys.contains(before), "and the manifest really was cleared")
    }

    /// The manifests are emptied at once and the tiles deleted a moment
    /// later, off the main actor. A tile claimed in between — the map is
    /// still drawn under Settings — would be moved to durable storage, folded
    /// into the emptied manifest and then deleted, leaving the hike naming a
    /// tile it does not have, known and so never saved again. So nothing is
    /// armed until the deletion is done, a selection made meanwhile included,
    /// and the hike selected by then is armed after.
    @Test("deleting every saved tile arms nothing until the tiles are gone")
    func deleteAllArmsNothingUntilTheTilesAreGone() async throws {
        let controller = makeController()
        let first = Fixture.hike(in: context, title: "First")
        let second = Fixture.hike(in: context, title: "Second")
        controller.hikeSelectionChanged(to: first)
        await controller.waitForActivation()

        controller.beginStorageAction()
        first.offlineDownloads.removeAll()
        first.autoSavedTileKeys.removeAll()
        let during = key(16, 33, 33)
        try await persist(key: during, tile: tile())
        controller.hikeSelectionChanged(to: second)
        #expect(!controller.isSaving(for: first), "nothing is saved for while the deletion is under way")
        #expect(!controller.isSaving(for: second), "the hike selected meanwhile included")
        #expect(!sandbox.isSaved(during), "so a tile drawn meanwhile is not claimed")

        await removeAllTiles()
        controller.endStorageAction()
        await controller.waitForActivation()
        #expect(controller.isSaving(for: second), "and the hike selected by then is saved for once it is done")
    }

    /// What a download over the ceiling is told it can free is what the
    /// reclaim then frees. The two read one walk, so a scope fixed in one is
    /// fixed in both; asked for everything, the reclaim takes exactly the
    /// tiles the prediction counted: both Stadia styles, never the download's
    /// own and never another provider's.
    @Test("a reclaim asked for everything frees exactly what was predicted")
    func reclaimFreesWhatWasPredicted() async throws {
        let outdoors = TileProvider.stadiaOutdoors.id
        let terrain = TileProvider.stamenTerrain.id
        let other = TileProvider.openStreetMap.id
        let protected = "\(outdoors)/14/8100/5000@2x"
        let candidates = [
            "\(outdoors)/14/8101/5000@2x",
            "\(outdoors)/14/8102/5000@2x",
            "\(terrain)/14/8103/5000@2x",
        ]
        let elsewhere = "\(other)/14/8104/5000@2x"
        for key in candidates + [protected, elsewhere] { try sandbox.save(key: key) }
        try sandbox.age(key: candidates[0], byDays: 30)

        let cache = sandbox.cache
        let predicted = await offMain {
            cache.reclaimableDurableBytes(forProviderID: terrain, protecting: [protected])
        }
        let freed = await offMain {
            cache.reclaimDurableBytes(forProviderID: terrain, protecting: [protected], byteCount: .max)
        }

        #expect(predicted == TileStore.tileByteCount * Int64(candidates.count))
        #expect(freed == predicted, "the reclaim frees what its prediction promised")
        #expect(candidates.allSatisfy { !sandbox.isSaved($0) })
        #expect(sandbox.isSaved(protected), "the download being made is never taken")
        #expect(sandbox.isSaved(elsewhere), "nor another license's tiles")
    }

    // MARK: - Bounding the cache

    /// The map cache is the one thing here that grows without anyone asking:
    /// every tile MapKit draws is written. A trim is what bounds it.
    @Test("browsing residue past the limit is trimmed back under it")
    func trimBringsCacheUnderTheLimit() async throws {
        let browsed = (0..<8).map { key(16, 20, $0) }
        for key in browsed { try sandbox.browse(key: key) }

        // A limit two tiles wide, so the trim has real work to do.
        let limit = TileStore.tileByteCount * 2
        let freed = await trim(claimedBy: [], limit: limit)
        #expect(freed > 0)

        let remaining = try await bytes(browsed)
        #expect(remaining <= limit, "the cache is back inside its bound")
    }

    /// The bound is on the cache, not on offline maps. A hike's saved tiles are
    /// what the user has for a trail with no signal, so no size limit may take
    /// them — however old they are.
    @Test("a trim never takes offline coverage, however old")
    func trimSparesCoverage() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let saved = key(16, 21, 0)
        try await persist(key: saved, tile: tile())
        controller.flushPendingKeys()
        // Older than anything else on disk, so a trim that could take it would.
        try sandbox.age(key: saved, byDays: 400)

        let browsed = (1..<6).map { key(16, 21, $0) }
        for key in browsed { try sandbox.browse(key: key) }

        let claimed = try await claimedKeys(of: hike)
        let freed = await trim(claimedBy: claimed, limit: TileStore.tileByteCount)
        #expect(freed > 0, "precondition: the trim did something")
        #expect(try await bytes([saved]) > 0, "the hike's offline map is not the cache's to reclaim")
        #expect(sandbox.isSaved(saved))
    }

    /// What goes is the ground the user has been away from longest — a tile
    /// fetched moments ago is the likeliest to be wanted again.
    @Test("the oldest tiles are the ones evicted")
    func trimEvictsOldestFirst() async throws {
        let stale = [key(16, 22, 0), key(16, 22, 1)]
        let fresh = [key(16, 22, 2), key(16, 22, 3)]
        for key in stale + fresh { try sandbox.browse(key: key) }
        for key in stale { try sandbox.age(key: key, byDays: 90) }

        // Four tiles on disk and room for three: the trim goes to 80% of the
        // limit rather than sitting exactly on it, so it takes two — which is
        // enough to see *which* two.
        _ = await trim(claimedBy: [], limit: TileStore.tileByteCount * 3)

        #expect(stale.allSatisfy { !sandbox.isBrowsed($0) }, "the 90-day-old tiles go")
        #expect(fresh.allSatisfy { sandbox.isBrowsed($0) }, "the ones just fetched stay")
    }

    /// Housekeeping runs on every launch, so the common case — a cache well
    /// inside its bound — has to cost nothing and delete nothing.
    @Test("a cache under the limit is left alone")
    func trimBelowLimitIsANoOp() async throws {
        let browsed = (0..<3).map { key(16, 23, $0) }
        for key in browsed { try sandbox.browse(key: key) }

        let freed = await trim(claimedBy: [], limit: TileCache.cacheByteLimit)
        #expect(freed == 0)
        #expect(browsed.allSatisfy { sandbox.isBrowsed($0) })
    }

    // MARK: - Expiration

    /// The sweep clears the browsing tier and leaves saved coverage alone.
    ///
    /// It used to take both, which is what deleted a hiker's downloaded map on
    /// the launch after its seventh day — the hike went on claiming tiles whose
    /// bytes were gone, and the claim was only discovered to be empty out of
    /// signal. Age now sends a durable tile to be refreshed on its next load;
    /// what bounds that tier is what hikes claim, not how old it is.
    @Test("launch cleanup expires the browsing tier and keeps saved coverage")
    func launchCleanupRemovesExpiredTiles() async throws {
        let staleBrowsed = key(16, 24, 0)
        let staleSaved = key(16, 24, 1)
        let freshBrowsed = key(16, 24, 2)
        try sandbox.browse(key: staleBrowsed)
        try sandbox.browse(key: staleSaved)
        try sandbox.browse(key: freshBrowsed)
        #expect(await promoteCachedTile(forKey: staleSaved))
        try sandbox.age(key: staleBrowsed, byDays: 8)
        try sandbox.age(key: staleSaved, byDays: 8)

        let removed = await removeExpiredTiles()

        #expect(removed >= 1)
        #expect(!sandbox.isBrowsed(staleBrowsed))
        #expect(sandbox.isSaved(staleSaved), "a saved map is not deleted for being a week old")
        #expect(sandbox.isBrowsed(freshBrowsed), "tiles inside the seven-day TTL remain cached")
    }

    /// Cache, unlike coverage, really is deleted where it lies: nobody asked
    /// for it, and the only cost of losing it is fetching it again.
    @Test("an expired browsing tile is deleted instead of being displayed")
    func displayLookupRejectsExpiredTile() async throws {
        let stale = key(16, 25, 0)
        try sandbox.browse(key: stale)
        try sandbox.age(key: stale, byDays: 8)
        let unavailableURL = try #require(URL(string: "file:///expired-tile-must-not-load"))

        let image = await sandbox.cache.loadTile(forKey: stale, url: unavailableURL)

        #expect(image == nil)
        #expect(!sandbox.isBrowsed(stale))
    }

}
