//
//  AutoSaveLifecycleTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// The deletion paths that free tiles by a hike's manifest, run during the
/// suspension `sceneWillResignActive` enters.
///
/// That matters because suspension only records a selection change, while
/// every deletion path in the app is specified as "flush first, then read the
/// manifest" — and an unflushed pending set is durable tiles on disk with
/// nothing left pointing at them.
@Suite("Auto-save lifecycle")
struct AutoSaveLifecycleTests {
    private let sandbox = TileSandbox()

    /// A tile inside the ridge fixture's corridor, saved through the same path
    /// the renderer uses so the store's pending set is populated for real.
    private func persistOneTile(key: String) async throws {
        try sandbox.browse(key: key)
        await offMain {
            sandbox.store.considerPersisting(key: key, z: 14, x: 2638, y: 6357)
        }
    }

    private func tileKey(_ id: String) -> String { "osm/14/2638/6357@2.0-\(id)" }

    /// The switch going off stands the selected hike down, which folds the
    /// last drain window's tiles into its manifest on the way.
    ///
    /// While suspended the announcement behind it stands nothing down, so that
    /// flush waits. That is safe only because `sceneWillResignActive` has
    /// folded the pending set in, and the store claims nothing from then on.
    @Test("the switch going off during suspension still keeps every tile that reached disk")
    func switchingOffWhileSuspendedLosesNothing() async throws {
        let context = try Fixture.modelContext()
        nonisolated(unsafe) var isOn = true
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil, isSwitchedOn: { isOn })
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let key = tileKey(UUID().uuidString)
        try await persistOneTile(key: key)
        #expect(sandbox.isSaved(key), "precondition: it really did reach durable storage")

        // The scene resigns active — a phone call, a swipe up, App Switcher.
        controller.sceneWillResignActive { /* scene resigned active */ }
        // …and the switch goes off, which flushes nothing yet.
        isOn = false
        controller.switchDidChange()

        #expect(
            hike.autoSavedTileKeys.contains(key),
            "the tile is durably on disk; the manifest is the only thing that can free it"
        )

        // And nothing new can be claimed in the window either.
        let laterKey = tileKey(UUID().uuidString)
        try await persistOneTile(key: laterKey)
        #expect(!sandbox.isSaved(laterKey), "a suspended store must not take new claims")

        // Back in front, the hike is stood down.
        controller.sceneDidBecomeActive()
        #expect(!controller.isSaving(for: hike))
    }

    /// The same window, reached the other way: deleting the hike outright.
    /// `standDown(for:)` flushes regardless of suspension, so this one must
    /// hold whether or not the scene's own fold ran first.
    @Test("deleting a hike folds in what it just saved, suspended or not")
    func deletingWhileSuspendedStillFlushes() async throws {
        let context = try Fixture.modelContext()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let key = tileKey(UUID().uuidString)
        try await persistOneTile(key: key)

        controller.sceneWillResignActive { /* scene resigned active */ }
        let standDown = try #require(
            controller.standDown(for: hike),
            "the active hike's stand-down is what a refused deletion would put back"
        )

        #expect(
            hike.autoSavedTileKeys.contains(key),
            "the delete path flushes past suspension so the tiles it frees are all of them"
        )
        // Nothing for a refused deletion to hand back, and that is right:
        // `sceneWillResignActive` folded this key under a save of its own, so
        // it is committed and a rollback cannot take it away. The stand-down
        // carries only the fold that is still unsaved.
        #expect(standDown.foldedKeys.isEmpty)
    }

    @Test("a refused deletion leaves the hike selected while the scene is away in its place")
    func refusedDeletionLeavesTheWaitingSelection() async throws {
        let context = try Fixture.modelContext()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let left = Fixture.hike(in: context, title: "Left")
        let next = Fixture.hike(in: context, title: "Next")
        controller.hikeSelectionChanged(to: left)
        await controller.waitForActivation()

        controller.sceneWillResignActive { /* scene resigned active */ }
        controller.hikeSelectionChanged(to: next)
        let standDown = try #require(controller.standDown(for: left))
        controller.restoreAfterRefusal(standDown, for: left)
        controller.sceneDidBecomeActive()

        #expect(controller.isSaving(for: next))
    }

    /// `sceneWillResignActive` appends the pending snapshot to the manifest
    /// and rolls it back if the save throws. The rollback removes by *count*
    /// (`removeSubrange(previousCount...)`), which is only correct while
    /// nothing else has appended in between — and what guarantees that is
    /// `flushPendingKeys()`'s own `isSuspended` guard, set before the append.
    @Test("a failed suspension save leaves the manifest exactly as it found it")
    func failedSuspensionSaveRestoresTheManifest() async throws {
        let context = try Fixture.modelContext()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        hike.autoSavedTileKeys = ["osm/14/1/1@2.0", "osm/14/1/2@2.0"]
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        let before = hike.autoSavedTileKeys

        try await persistOneTile(key: tileKey(UUID().uuidString))

        struct SaveFailed: Error {}
        controller.sceneWillResignActive { throw SaveFailed() }

        #expect(hike.autoSavedTileKeys == before, "a failed save must not leave a half-written manifest")
    }

    /// Re-selecting the hike that is already active takes `activate`'s early
    /// return: it must neither rebuild the corridor nor replace the store's
    /// state, or the pending key saved a moment ago would be dropped or folded
    /// in twice. The app does exactly this on every selection change —
    /// `OpenHikesModel.selectedHikeDidChange` and `HikeDetailView`'s `.task`
    /// both call `hikeSelectionChanged` for one tap.
    @Test("re-selecting the same hike doesn't lose or duplicate its pending tiles")
    func reactivatingTheSameHikeIsIdempotent() async throws {
        let context = try Fixture.modelContext()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let key = tileKey(UUID().uuidString)
        try await persistOneTile(key: key)

        // The two call sites that both fire for one tap.
        controller.hikeSelectionChanged(to: hike)
        controller.hikeSelectionChanged(to: hike)
        controller.flushPendingKeys()

        #expect(hike.autoSavedTileKeys.filter { $0 == key }.count == 1, "one tile, one entry")
    }

    /// `sceneWillResignActive` leaves the store refusing new claims, and
    /// `sceneDidBecomeActive` announces the selection, which returns early for
    /// the hike it is already on. Without a resume on that way out, auto-save
    /// would decline every tile for the rest of the session, silently, with
    /// the switch still on.
    ///
    /// It also must not resume by re-activating: `beginActiveHike` installs an
    /// empty corridor, which rejects everything until the rebuild lands.
    @Test("returning to the foreground resumes saving for the hike already selected", arguments: [false, true])
    func returningResumesSaving(selectedAgain: Bool) async throws {
        let context = try Fixture.modelContext()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        controller.sceneWillResignActive { /* scene resigned active */ }
        // SwiftUI can publish the selection again while the scene is inactive.
        if selectedAgain { controller.hikeSelectionChanged(to: hike) }
        controller.sceneDidBecomeActive()

        let key = tileKey(UUID().uuidString)
        try await persistOneTile(key: key)
        #expect(sandbox.isSaved(key), "auto-save must claim tiles again once the scene is active")

        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys.contains(key))
    }

    /// The map can still hold a hike deleted while the scene was away, by
    /// another device for one.
    @Test("a hike selected and then deleted while the scene is away is not saved for")
    func hikeDeletedWhileAwayIsNotSavedFor() throws {
        let context = try Fixture.modelContext()
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        let hike = Fixture.hike(in: context)
        try context.save()

        controller.sceneWillResignActive { /* scene resigned active */ }
        controller.hikeSelectionChanged(to: hike)
        context.delete(hike)
        try context.save()
        controller.sceneDidBecomeActive()

        #expect(!controller.isSaving(for: hike))
    }
}
