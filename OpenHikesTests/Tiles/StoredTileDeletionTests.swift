//
//  StoredTileDeletionTests.swift
//  OpenHikesTests
//
//  The Delete button on a hike's "Offline tiles" row. The emptied manifests are
//  saved before a file is erased: a claim with no file behind it looks
//  satisfied, so no sweep would see the hole, while a tile nothing claims is
//  reclaimed by the next launch trim.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

private struct ClaimReadFailure: Error {}

@Suite("Deleting a hike's saved map")
struct StoredTileDeletionTests {
    /// The tile both hikes claim, and the one only the deleting hike does.
    private static let sharedKey = "osm/14/8723/5685@2.0"
    private static let exclusiveKey = "osm/14/8724/5685@2.0"
    /// Inside the ridge fixture's corridor, so that the auto-save store claims
    /// it.
    nonisolated private static let corridorKey = "osm/14/2638/6357@2.0"
    nonisolated private static let corridorTile = (z: 14, x: 2638, y: 6357)

    private let sandbox = TileSandbox()
    private let context: ModelContext

    init() throws {
        context = try Fixture.modelContext()
    }

    /// Two saved hikes that claim exactly the two tiles on disk.
    private func sandboxWithSharedTile() throws -> (deleting: Hike, survivor: Hike) {
        try sandbox.save(key: Self.sharedKey)
        try sandbox.save(key: Self.exclusiveKey)
        let deleting = Fixture.hike(in: context, title: "Deleting its map")
        let survivor = Fixture.hike(in: context, title: "Still on the device")
        deleting.autoSavedTileKeys = [Self.sharedKey, Self.exclusiveKey]
        survivor.autoSavedTileKeys = [Self.sharedKey]
        try context.save()
        return (deleting, survivor)
    }

    // MARK: What the commit carries

    @Test("the emptied manifest is on disk before a single tile file is erased")
    func deletionSavesBeforeErasing() async throws {
        let (deleting, survivor) = try sandboxWithSharedTile()

        var keysAtCommit: Int?
        var tilesAtCommit: (shared: Bool, exclusive: Bool)?
        let outcome = StoredTileDeletion.delete(
            storedTilesOf: deleting,
            autoSave: AutoSaveController(store: sandbox.store, drainInterval: nil),
            fetchingHikes: { [deleting, survivor] },
            save: { modelContext in
                keysAtCommit = deleting.autoSavedTileKeys.count
                tilesAtCommit = (sandbox.isSaved(Self.sharedKey), sandbox.isSaved(Self.exclusiveKey))
                try modelContext.save()
            }
        )

        guard case let .committed(deletionPlan) = outcome else {
            Issue.record("the deletion was refused")
            return
        }
        #expect(keysAtCommit == 0, "the emptied manifest is what the save is for")
        #expect(
            tilesAtCommit?.shared == true && tilesAtCommit?.exclusive == true,
            """
            A tile erased before the commit is one a refused save brings the claim back for: the hike \
            goes on reporting a saved map that is not there, and nothing can re-download it.
            """
        )

        await deletionPlan.removeExclusiveTiles(from: sandbox.cache)
        #expect(!sandbox.isSaved(Self.exclusiveKey), "and then the tiles really do go")
        #expect(sandbox.isSaved(Self.sharedKey), "except the one the surviving hike still claims")
        #expect(survivor.autoSavedTileKeys == [Self.sharedKey])
    }

    // MARK: A store that says no

    @Test("a refused save deletes nothing and leaves the manifest claiming what is there")
    func refusedSaveKeepsEveryTile() throws {
        let (deleting, survivor) = try sandboxWithSharedTile()

        let outcome = StoredTileDeletion.delete(
            storedTilesOf: deleting,
            autoSave: AutoSaveController(store: sandbox.store, drainInterval: nil),
            fetchingHikes: { [deleting, survivor] },
            save: { _ in throw CocoaError(.fileWriteUnknown) }
        )

        guard case .refused(.notSaved) = outcome else {
            Issue.record("a save that threw must be reported as a refusal the screen can say")
            return
        }
        #expect(
            Set(deleting.autoSavedTileKeys) == [Self.sharedKey, Self.exclusiveKey],
            "a manifest left empty in the context is coverage the next autosave forgets without a word"
        )
        #expect(sandbox.isSaved(Self.sharedKey))
        #expect(sandbox.isSaved(Self.exclusiveKey), "and nothing was deleted for a change that never landed")
    }

    /// Standing auto-save down folds the last drain window's tiles into the
    /// manifest, which the refusal then restores to what it was before them.
    /// Left at that, a save that failed for a moment would cost those tiles at
    /// the next launch trim, and stop auto-saving a hike still on screen.
    @Test("a refused save gives the hike back its auto-save and the tiles it had just folded in")
    func refusedSaveRestoresAutoSave() async throws {
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        try sandbox.browse(key: Self.corridorKey)
        let store = sandbox.store
        await offMain {
            store.considerPersisting(
                key: Self.corridorKey,
                z: Self.corridorTile.z,
                x: Self.corridorTile.x,
                y: Self.corridorTile.y
            )
        }
        try #require(sandbox.isSaved(Self.corridorKey), "precondition: the tile really did reach durable storage")
        try #require(
            hike.autoSavedTileKeys.isEmpty,
            "precondition: the claim is still only in the store's pending set"
        )

        let outcome = StoredTileDeletion.delete(
            storedTilesOf: hike,
            autoSave: controller,
            fetchingHikes: { [hike] },
            save: { _ in throw CocoaError(.fileWriteUnknown) }
        )

        guard case .refused(.notSaved) = outcome else {
            Issue.record("a save that threw must be reported as a refusal")
            return
        }
        #expect(
            hike.autoSavedTileKeys == [Self.corridorKey],
            """
            The fold has to land on top of the restored manifest. Without it the tile is durable, claimed \
            by nobody, and deleted at the next launch trim — for a hike the hiker still has.
            """
        )
        #expect(controller.isSaving(for: hike), "nothing else re-arms it: the selection never changed")
        #expect(sandbox.isSaved(Self.corridorKey))
    }

    /// The hike is still selected and the switch still on, so the stand-down is
    /// all that keeps the next pan from saving the map again, or from claiming
    /// a tile the plan is about to delete.
    @Test("a deletion that lands leaves the hike unsaved-for until it is selected again")
    func committedDeletionStandsAutoSaveDown() async throws {
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        try #require(controller.isSaving(for: hike), "precondition: the hike is being saved for")

        let outcome = StoredTileDeletion.delete(
            storedTilesOf: hike, autoSave: controller, fetchingHikes: { [hike] }
        )

        guard case .committed = outcome else {
            Issue.record("the deletion was refused")
            return
        }
        #expect(!controller.isSaving(for: hike))
        try sandbox.browse(key: Self.corridorKey)
        let (store, tile) = (sandbox.store, Self.corridorTile)
        await offMain { store.considerPersisting(key: Self.corridorKey, z: tile.z, x: tile.x, y: tile.y) }
        #expect(!sandbox.isSaved(Self.corridorKey), "the next pan must not save the map again")

        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        #expect(controller.isSaving(for: hike), "selecting the hike again is what saves for it again")
    }

    /// The hike's own claim is read once nothing more can be saved for it. The
    /// map goes on drawing while the other claims are read, and a tile the plan
    /// lacks would stay on the disk with no hike claiming it.
    @Test("a tile saved while the other claims are read goes with the map")
    func tileSavedDuringTheReadsIsFreed() async throws {
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        try sandbox.browse(key: Self.corridorKey)

        let (store, tile) = (sandbox.store, Self.corridorTile)
        let outcome = StoredTileDeletion.delete(
            storedTilesOf: hike,
            autoSave: controller,
            fetchingHikes: {
                let isDrawn = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .userInitiated).async {
                    store.considerPersisting(key: Self.corridorKey, z: tile.z, x: tile.x, y: tile.y)
                    isDrawn.signal()
                }
                isDrawn.wait()
                #expect(sandbox.isSaved(Self.corridorKey), "precondition: the tile is durable")
                return [hike]
            }
        )

        guard case let .committed(deletionPlan) = outcome else {
            Issue.record("the deletion was refused")
            return
        }
        #expect(hike.autoSavedTileKeys.isEmpty)
        await deletionPlan.removeExclusiveTiles(from: sandbox.cache)
        #expect(!sandbox.isSaved(Self.corridorKey))
    }

    // MARK: The hike that is not the one being deleted

    /// A delete from the list can find another hike buffering. Its keys are only
    /// in ``AutoSaveTileStore``'s pending set for a couple of seconds, so a
    /// survivor set read from the manifests alone would free tiles that hike
    /// claims a moment later. `standDown(for:)` cannot cover it, because it
    /// stands down the doomed hike.
    @Test("a tile the surviving hike has only just saved is not freed")
    func survivorsPendingKeysAreNotFreed() async throws {
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let deleting = Fixture.hike(in: context, title: "Deleting its map")
        let survivor = Fixture.hike(in: context, title: "Being browsed")
        // Claimed outright, so it is in the plan unless the survivor's claim
        // takes it back out.
        deleting.autoSavedTileKeys = [Self.corridorKey]
        try context.save()
        controller.hikeSelectionChanged(to: survivor)
        await controller.waitForActivation()

        try sandbox.browse(key: Self.corridorKey)
        let store = sandbox.store
        await offMain {
            store.considerPersisting(
                key: Self.corridorKey,
                z: Self.corridorTile.z,
                x: Self.corridorTile.x,
                y: Self.corridorTile.y
            )
        }
        try #require(sandbox.isSaved(Self.corridorKey), "precondition: the tile is durable")
        try #require(
            survivor.autoSavedTileKeys.isEmpty,
            "precondition: and claimed by nothing but the store's pending set"
        )

        let outcome = StoredTileDeletion.delete(
            storedTilesOf: deleting,
            autoSave: controller,
            fetchingHikes: { [deleting, survivor] }
        )

        guard case let .committed(deletionPlan) = outcome else {
            Issue.record("the deletion was refused")
            return
        }
        #expect(
            survivor.autoSavedTileKeys == [Self.corridorKey],
            "the fold is what puts the survivor's newest tiles into the set the plan is read against"
        )
        #expect(await offMain { deletionPlan.exclusiveTileKeys() }.isEmpty, "so the plan frees nothing")
        await deletionPlan.removeExclusiveTiles(from: sandbox.cache)
        #expect(
            sandbox.isSaved(Self.corridorKey),
            "a tile the surviving hike saved seconds ago, and goes on claiming, is still on the device"
        )
    }

    // MARK: A claim that cannot be read

    enum Unreadable: CaseIterable, Sendable {
        case library
        case survivingHike
        case deletingHike
    }

    /// Every read that can refuse happens before the first write.
    @Test("a claim that cannot be read refuses before anything is written", arguments: Unreadable.allCases)
    func unreadableClaimWritesNothing(_ unreadable: Unreadable) async throws {
        let (deleting, survivor) = try sandboxWithSharedTile()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        controller.hikeSelectionChanged(to: deleting)
        await controller.waitForActivation()

        // The fault fails only a record that has not been read yet.
        switch unreadable {
        case .library: break
        case .survivingHike: survivor.cachedLocalState = nil
        case .deletingHike: deleting.cachedLocalState = nil
        }
        let outcome = HikeLocalState.$lookupFault.withValue(.init(ClaimReadFailure())) {
            StoredTileDeletion.delete(
                storedTilesOf: deleting,
                autoSave: controller,
                fetchingHikes: {
                    if unreadable == .library { throw ClaimReadFailure() }
                    return [deleting, survivor]
                }
            )
        }

        guard case .refused(.claimsUnreadable) = outcome else {
            Issue.record("a claim set that could not be established must refuse, and say which refusal it is")
            return
        }
        #expect(Set(deleting.autoSavedTileKeys) == [Self.sharedKey, Self.exclusiveKey])
        #expect(
            controller.isSaving(for: deleting),
            "auto-save is stood down by a deletion, not by an attempt at one"
        )
        #expect(sandbox.isSaved(Self.sharedKey))
        #expect(sandbox.isSaved(Self.exclusiveKey))
    }
}
