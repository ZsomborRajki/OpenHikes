//
//  AutoSaveRouteEditTests.swift
//  OpenHikesTests
//
//  Edit Route saves into the hike it edits, so the controller sees the same
//  hike ID announced again with a different line. Its corridor has to follow
//  that line — keyed on the ID alone, it kept the old one and refused every
//  tile around a moved or added section until the hike was selected again.
//  And it has to keep the corridor for the same line announced again, even
//  as a new read of it: while the hikes list is up, any save tells the line's
//  watch it was written (#1228).
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@Suite("Auto-save after a route edit")
struct AutoSaveRouteEditTests {
    private let sandbox = TileSandbox()
    private let context: ModelContext

    init() throws {
        context = try Fixture.modelContext()
    }

    /// The fixture's ridge moved about 11 km north — well clear of the
    /// original's 1.5 km corridor, so a tile on one line is outside the other.
    private static let movedRoute = Fixture.ridgeRoute.map { point in
        var moved = point
        moved.latitude += 0.1
        return moved
    }

    private func makeController() -> AutoSaveController {
        AutoSaveController(store: sandbox.store, drainInterval: nil)
    }

    /// Offers one browsed tile on `point` to the store, through the
    /// tile-thread path.
    private func persist(key: String, on point: RouteCoordinate, z: Int = 17) async throws {
        let x = SlippyTileMath.tileX(point.longitude, z: z)
        let y = SlippyTileMath.tileY(point.latitude, z: z)
        try sandbox.browse(key: key)
        await offMain { sandbox.store.considerPersisting(key: key, z: z, x: x, y: y) }
    }

    @Test("a tile on the edited line is saved without selecting the hike again")
    func editedRouteMovesTheCorridor() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        hike.replaceRoute(with: Self.movedRoute)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let newKey = "autosave-route-edit/17/new@2.0"
        try await persist(key: newKey, on: Self.movedRoute[2])
        let oldKey = "autosave-route-edit/17/old@2.0"
        try await persist(key: oldKey, on: Fixture.ridgeRoute[2])

        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys == [newKey], "only the edited line's corridor should claim tiles")
    }

    /// The pending set is the only record of tiles saved since the last
    /// drain, and they are already on disk. Re-preparing the corridor must not
    /// replace the store's ownership state the way selecting another hike does.
    @Test("tiles saved before the edit stay the hike's own")
    func editKeepsPendingOwnership() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let savedKey = "autosave-route-edit/17/before@2.0"
        try await persist(key: savedKey, on: Fixture.ridgeRoute[2])

        hike.replaceRoute(with: Self.movedRoute)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys == [savedKey])
    }

    /// Hike detail re-announces its hike every time its route task restarts,
    /// coming back from a pushed screen included. With the line unchanged that
    /// must stay a no-op: rebuilding would empty the corridor until the build
    /// landed, refusing tiles drawn in the meantime.
    @Test("re-announcing an unchanged route keeps the corridor in place")
    func unchangedRouteIsNotRebuilt() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        controller.hikeSelectionChanged(to: hike)

        let key = "autosave-route-edit/17/same@2.0"
        try await persist(key: key, on: Fixture.ridgeRoute[2])
        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys == [key], "the prepared corridor should still be claiming")
    }

    /// A write of the line it already had, as a save's refresh tells it, is a
    /// new read and not a new line. Compared before anything is rebuilt, the
    /// corridor stays up meanwhile: a tile drawn while the second read is
    /// still held at its fetch is claimed.
    @Test("a line written again unchanged keeps the corridor while it is compared")
    func rewrittenUnchangedRouteKeepsTheCorridor() async throws {
        let held = HeldLineFetch(holding: 2)
        defer { held.open() }
        let controller = AutoSaveController(
            store: sandbox.store,
            drainInterval: nil,
            lines: SelectedLine(fetch: held.fetch)
        )
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        hike.replaceRoute(with: hike.route)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        let key = "autosave-route-edit/17/rewritten@2.0"
        try await persist(key: key, on: Fixture.ridgeRoute[2])
        held.open()
        await controller.waitForActivation()

        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys == [key], "the corridor in place should still be claiming")
    }

    /// A selection made while the scene is inactive waits for it to come
    /// back — another hike, or none. A line written meanwhile to the hike
    /// being left — any save, while the hikes list is up (#1228) — is no
    /// reason to put that hike back in the selection's place.
    @Test(
        "a line written while another selection waits for the scene leaves that selection to it",
        arguments: [false, true]
    )
    func lineWrittenUnderADeferredSelectionKeepsIt(deselecting: Bool) async {
        let controller = makeController()
        let left = Fixture.hike(in: context, title: "Left")
        let next = Fixture.hike(in: context, title: "Next")
        controller.hikeSelectionChanged(to: left)
        await controller.waitForActivation()

        controller.sceneWillResignActive { /* nothing to save */ }
        controller.hikeSelectionChanged(to: deselecting ? nil : next)
        left.replaceRoute(with: Self.movedRoute)
        // Ordered after the hop the line's watch enqueued at the write, which
        // is what announced `left` again: there is no effect of its own to
        // wait for once it no longer does.
        await settleDelegateHop()
        controller.sceneDidBecomeActive()
        await controller.waitForActivation()

        #expect(controller.isSaving(for: next) == !deselecting)
        #expect(!controller.isSaving(for: left), "the hike being left is not put back, whatever was selected")
    }

    /// The scene's return looks at the line once more. The store must claim
    /// nothing along the old line while it does.
    @Test(
        "a line read as too short while the scene is away claims nothing as it comes back",
        arguments: [false, true]
    )
    func lineTooShortWhileAwayClaimsNothing(announcedAgain: Bool) async throws {
        let held = HeldLineFetch(holding: 2)
        defer { held.open() }
        let controller = AutoSaveController(
            store: sandbox.store,
            drainInterval: nil,
            lines: SelectedLine(fetch: held.fetch)
        )
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        hike.replaceRoute(with: Array(Fixture.ridgeRoute.prefix(1)))
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        controller.sceneWillResignActive { /* nothing to save */ }
        if announcedAgain { controller.reannounceSelection(hike) }
        held.open()
        await controller.waitForActivation()

        controller.sceneDidBecomeActive()
        let key = "autosave-route-edit/17/short@2.0"
        try await persist(key: key, on: Fixture.ridgeRoute[2])
        await controller.waitForActivation()
        #expect(!sandbox.isSaved(key))
        #expect(!controller.isSaving(for: hike))
    }

    @Test("a line read as too short while the scene is away keeps the tiles a failed save left waiting")
    func lineTooShortWhileAwayKeepsWaitingTiles() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        let key = "autosave-route-edit/17/waiting@2.0"
        try await persist(key: key, on: Fixture.ridgeRoute[2])

        hike.replaceRoute(with: Array(Fixture.ridgeRoute.prefix(1)))
        // The store answers neither the save nor the manifest's row.
        let refusal = CocoaError(.fileReadUnknown)
        HikeLocalState.$lookupFault.withValue(.init(refusal)) {
            controller.hikeSelectionChanged(to: hike)
            controller.sceneWillResignActive { throw refusal }
        }
        await controller.waitForActivation()

        controller.sceneWillResignActive { try context.save() }
        #expect(hike.autoSavedTileKeys == [key])
    }

    @Test("a short line written over before it was read leaves the corridor up while the scene is away")
    func shortLineWrittenOverWhileAwayKeepsTheCorridor() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        hike.replaceRoute(with: Array(Fixture.ridgeRoute.prefix(1)))
        controller.hikeSelectionChanged(to: hike)
        controller.sceneWillResignActive { /* nothing to save */ }
        hike.replaceRoute(with: Fixture.ridgeRoute)
        await controller.waitForActivation()

        controller.sceneDidBecomeActive()
        let key = "autosave-route-edit/17/restored@2.0"
        try await persist(key: key, on: Fixture.ridgeRoute[2])
        #expect(sandbox.isSaved(key))
    }

    /// A second edit landing before the first one's corridor is ready: only
    /// the newest line may end up in the store.
    @Test("an edit superseded before its corridor is ready is never installed")
    func supersededEditIsDiscarded() async throws {
        let controller = makeController()
        let hike = Fixture.hike(in: context)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        hike.replaceRoute(with: Self.movedRoute)
        controller.hikeSelectionChanged(to: hike)
        hike.replaceRoute(with: Fixture.ridgeRoute)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        let movedKey = "autosave-route-edit/17/superseded@2.0"
        try await persist(key: movedKey, on: Self.movedRoute[2])
        let currentKey = "autosave-route-edit/17/current@2.0"
        try await persist(key: currentKey, on: Fixture.ridgeRoute[2])

        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys == [currentKey])
    }

    /// The same, with the superseded line's read held until the newer
    /// corridor is up. That line is one point long, which would stand the
    /// hike down, so its answer has to be dropped however late it comes.
    @Test("a superseded line read after the newer corridor is up does not stand the hike down")
    func lateSupersededLineIsDropped() async throws {
        let held = HeldLineFetch(holding: 2)
        defer { held.open() }
        let controller = AutoSaveController(
            store: sandbox.store,
            drainInterval: nil,
            lines: SelectedLine(fetch: held.fetch)
        )
        let hike = Fixture.hike(in: context)
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()

        hike.replaceRoute(with: Array(Self.movedRoute.prefix(1)))
        try context.save()
        controller.hikeSelectionChanged(to: hike)
        // Takes hold of this activation before the next one replaces it.
        let superseded = Task { await controller.waitForActivation() }
        await settleDelegateHop()

        // Not saved, so the held fetch still finds the one-point line.
        hike.replaceRoute(with: Self.movedRoute)
        controller.hikeSelectionChanged(to: hike)
        await controller.waitForActivation()
        held.open()
        await superseded.value

        #expect(controller.isSaving(for: hike))
        let key = "autosave-route-edit/17/late@2.0"
        try await persist(key: key, on: Self.movedRoute[2])
        controller.flushPendingKeys()
        #expect(hike.autoSavedTileKeys == [key], "the newer line's corridor should still be claiming")
    }
}
