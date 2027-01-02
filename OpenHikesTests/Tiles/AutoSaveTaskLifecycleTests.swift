//
//  AutoSaveTaskLifecycleTests.swift
//  OpenHikesTests
//
//  What happens to ``AutoSaveController``'s two tasks when the controller
//  itself goes away: the drain ends, and an activation in flight publishes
//  nothing. A final release off the main actor only schedules the
//  `isolated deinit` that cancels them (SE-0371), so each is read through its
//  effect: the store's own observer count, and a tile the corridor would
//  have claimed.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Auto-save task lifecycle")
struct AutoSaveTaskLifecycleTests {
    private let sandbox = TileSandbox()

    /// In the corridor the fixture route builds, so whether the store claims
    /// it is exactly the question "did a prepared corridor ever land?".
    private func tileKey() -> String { "osm/14/2638/6357@2.0-\(UUID().uuidString)" }

    private func persistTile(key: String) async throws {
        try sandbox.browse(key: key)
        await offMain {
            sandbox.store.considerPersisting(key: key, z: 14, x: 2638, y: 6357)
        }
    }

    /// The drain waits on ``AutoSaveTileStore/pendingKeySignals()`` and nothing
    /// else ever ends that wait, so a controller released without cancelling it
    /// leaves a task suspended on the store for the rest of the process —
    /// holding the store, and folding for a hike no one can reach. The store
    /// drops the stream's continuation when it terminates, which is the
    /// observable half.
    @Test("releasing the controller ends its drain")
    func releasingTheControllerEndsTheDrain() async {
        var controller: AutoSaveController? = AutoSaveController(
            store: sandbox.store,
            drainInterval: .zero
        )
        #expect(controller != nil, "precondition: the controller was built")

        await settleDelegateHop(until: "the drain to start waiting on the store") {
            sandbox.store.pendingSignalObserverCount == 1
        }
        #expect(
            sandbox.store.pendingSignalObserverCount == 1,
            "precondition: the drain really is waiting, so there is something to end"
        )

        controller = nil

        await settleDelegateHop(until: "the drain to stop waiting on the store") {
            sandbox.store.pendingSignalObserverCount == 0
        }
        #expect(
            sandbox.store.pendingSignalObserverCount == 0,
            "a drain nothing cancels stays suspended on the store for the life of the process"
        )
    }

    /// The negative half of the pair below: waits for the activation, then
    /// offers the tile.
    @Test("an activation in flight publishes nothing once the controller is gone")
    func activationCannotPublishAfterRelease() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        var controller: AutoSaveController? = AutoSaveController(
            store: sandbox.store,
            drainInterval: nil
        )
        controller?.hikeSelectionChanged(to: hike)
        let activation = try #require(controller?.activationTask)
        controller = nil
        await activation.value

        let key = tileKey()
        try await persistTile(key: key)

        #expect(
            !sandbox.isSaved(key),
            "a corridor published for a released controller would claim tiles nothing can ever free"
        )
        #expect(
            hike.autoSavedTileKeys.isEmpty,
            "and nothing can reach the manifest either"
        )
    }

    /// The control, so the assertion above is about the release rather than
    /// about a tile that was never claimable: the same hike, the same tile, a
    /// controller that is still held — and the corridor does land.
    @Test("a held controller does claim that tile")
    func aHeldControllerClaimsTheSameTile() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let controller = AutoSaveController(store: sandbox.store, drainInterval: nil)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let key = tileKey()
        try await persistTile(key: key)

        #expect(sandbox.isSaved(key), "precondition for the release test: this tile is claimable")
        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys.contains(key))
    }
}
