//
//  AutoSaveController.swift
//  OpenHikes
//
//  Which hike, if any, browsed tiles are being kept for, and the folding of
//  newly saved tile keys from ``AutoSaveTileStore`` into that hike's manifest.
//
//  Whether any hike is saved for is one switch for the device, *Auto-Save
//  Tiles* in Settings. Which one is the map's selection.
//

import CoreLocation
import Foundation
import OpenHikesData
import os

@Observable
final class AutoSaveController {
    private static let logger = Logger(subsystem: "OpenHikes", category: "AutoSaveTiles")

    /// Weak, so this never keeps a deleted hike around.
    private weak var activeHike: Hike?
    /// The hike the map has selected, whether or not it is being saved for:
    /// what the switch arms when it goes on, and what a storage action puts
    /// back.
    @ObservationIgnored private(set) weak var selectedHike: Hike?
    /// The selected hike whose saved map the hiker deleted, not saved for until
    /// the map selects a hike anew. See ``holdDown(_:)``.
    @ObservationIgnored private var heldHikeID: UUID?
    /// Storage actions under way. While one is, nothing is armed. See
    /// ``beginStorageAction()``.
    @ObservationIgnored private var storageActions = 0
    /// The read ``activeHike``'s corridor was last asked for. The hike's ID
    /// cannot tell a re-selection from a new route, because Edit Route saves
    /// into the same hike. ``SelectedLine`` hands out the same read until the
    /// line is written.
    @ObservationIgnored private var activeLine: SelectedLine.Read?
    /// The read whose line the store's corridor was built from. `nil` until the
    /// hike's first corridor lands.
    @ObservationIgnored private var corridorLine: SelectedLine.Read?
    /// The watch on ``activeHike``'s line, so a line written under it is
    /// followed without the hike being announced again.
    @ObservationIgnored private var lineWrite: SelectedLine.Write?
    /// Where a hike's line is read, off the main actor.
    @ObservationIgnored private let lines: SelectedLine
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private var activationTask: Task<Void, Never>?
    @ObservationIgnored private var isSuspended = false
    @ObservationIgnored private var hasDeferredSelectionChange = false
    private weak var deferredHike: Hike?
    /// Injectable, so a test drives a store with its own active hike and
    /// directories.
    @ObservationIgnored private let store: AutoSaveTileStore
    /// Whether the map draws raster tiles at all. With one of Apple's maps
    /// selected nothing is fetched, so arming would build a route-sized
    /// ``TileCorridor`` for a hike that can never claim a tile.
    ///
    /// A closure rather than a `UserDefaults` read, or every auto-save suite
    /// would depend on the map the developer last picked in the test host.
    @ObservationIgnored private let mapRendersTiles: () -> Bool
    /// Whether the hiker has asked for browsed tiles to be kept,
    /// ``SettingsSwitch/autoSaveTiles``. Read at each announcement.
    @ObservationIgnored private let isSwitchedOn: () -> Bool

    /// - Parameter drainInterval: How long a burst of newly saved tiles gathers
    ///   before it is folded into the hike's manifest. A coalescing window, not
    ///   a poll: the task sleeps only once
    ///   ``AutoSaveTileStore/pendingKeySignals()`` has said there is something
    ///   to fold. `nil` disables the drain, for a suite that asserts on when a
    ///   key moves and would race it.
    init(
        store: AutoSaveTileStore = .shared,
        drainInterval: Duration? = .seconds(2),
        lines: SelectedLine = SelectedLine(),
        isSwitchedOn: @escaping () -> Bool = { true },
        mapRendersTiles: @escaping () -> Bool = { true }
    ) {
        self.store = store
        self.lines = lines
        self.isSwitchedOn = isSwitchedOn
        self.mapRendersTiles = mapRendersTiles
        guard let drainInterval else { return }
        drainTask = Task { [weak self, store] in
            for await _ in store.pendingKeySignals() {
                try? await Task.sleep(for: drainInterval)
                guard let self, !Task.isCancelled else { break }
                flushPendingKeys()
            }
        }
    }

    /// Without the cancel the drain stays suspended on its iterator for the
    /// life of the store. A final release off the main actor runs this late,
    /// which is harmless: both tasks hold `self` weakly and re-check it after
    /// every suspension (`AutoSaveTaskLifecycleTests`).
    isolated deinit {
        drainTask?.cancel()
        activationTask?.cancel()
    }

    /// Called whenever the map's selected hike changes. Ends a hold; see
    /// ``holdDown(_:)``.
    func hikeSelectionChanged(to hike: Hike?) {
        heldHikeID = nil
        announce(hike)
    }

    /// Called when the selection has not changed but what auto-save makes of it
    /// may have: another map, or the line read again. Leaves a hold in place,
    /// so neither starts saving again a map the hiker just deleted.
    func reannounceSelection(_ hike: Hike?) {
        announce(hike)
    }

    /// Stands auto-save down for Settings' delete-all, which empties every
    /// hike's manifest and then deletes the tiles off the main actor. Folds in
    /// what was saved since the last drain first, so it cannot land in an
    /// emptied manifest.
    ///
    /// Nothing is armed until ``endStorageAction()``, and a selection made
    /// meanwhile is only recorded: a tile claimed before the deletion lands
    /// would be deleted with its key left in the manifest, known and so never
    /// saved again.
    func beginStorageAction() {
        storageActions += 1
        announce(selectedHike)
    }

    /// Ends what ``beginStorageAction()`` began, arming the hike selected by
    /// then. A hold stays in place. Called where nothing was cleared, too.
    func endStorageAction() {
        storageActions = max(storageActions - 1, 0)
        guard storageActions == 0 else { return }
        announce(selectedHike.flatMap { $0.isAttached ? $0 : nil })
    }

    private func announce(_ hike: Hike?) {
        selectedHike = hike
        let eligibleHike = hike.flatMap { isEligible && storageActions == 0 && $0.id != heldHikeID ? $0 : nil }
        guard !isSuspended else {
            deferredHike = eligibleHike
            hasDeferredSelectionChange = true
            return
        }
        applySelection(eligibleHike)
    }

    /// Called when *Auto-Save Tiles* is switched in Settings, so the selected
    /// hike starts or stops being saved for at once. The hiker is asking about
    /// auto-save, so it ends a hold too.
    ///
    /// A hike deleted since it was announced is not announced again: reading
    /// its line would read a row that is gone.
    func switchDidChange() {
        heldHikeID = nil
        announce(selectedHike.flatMap { $0.isAttached ? $0 : nil })
    }

    /// Whether the selected hike should be auto-saving now. That it also needs
    /// a line worth a corridor is asked once the line is read
    /// (``prepareCorridor(for:line:)``): counting the points here would decode
    /// the whole route on the main actor. Until then the store's empty corridor
    /// claims nothing.
    private var isEligible: Bool {
        isSwitchedOn() && mapRendersTiles()
    }

    /// Whether tiles browsed now are being kept for `hike`, which its screen
    /// says (``HikeMapCard``).
    func isSaving(for hike: Hike) -> Bool {
        activeHike?.id == hike.id
    }

    func isCapReached(for hike: Hike) -> Bool {
        store.isCapReached(for: hike.id)
    }

    /// Stops background tile work from claiming anything after the final
    /// lifecycle flush. Pending keys are acknowledged only once SwiftData has
    /// saved the manifest.
    func sceneWillResignActive(save: () throws -> Void) {
        isSuspended = true
        let hike = activeHike
        let newKeys = hike.map { store.suspendAndSnapshotPendingKeys(for: $0.id) } ?? []

        let previousCount = hike?.autoSavedTileKeys.count ?? 0
        hike?.autoSavedTileKeys.append(contentsOf: newKeys)
        do {
            try save()
            if let hike {
                store.acknowledgePendingKeys(newKeys, for: hike.id)
            }
        } catch {
            hike?.autoSavedTileKeys.removeSubrange(previousCount...)
            Self.logger.error(
                "Could not persist auto-saved tile ownership: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    func sceneDidBecomeActive() {
        isSuspended = false
        if hasDeferredSelectionChange {
            let hike = deferredHike
            deferredHike = nil
            hasDeferredSelectionChange = false
            applySelection(hike)
        } else if let hike = activeHike {
            store.resumePersisting(for: hike.id)
        }
        // Nothing signals while the scene is inactive, so what
        // `sceneWillResignActive` could not acknowledge is folded in here.
        flushPendingKeys()
    }

    /// What it takes to put auto-save back after a deletion the store refused.
    /// The keys have left ``AutoSaveTileStore``'s pending set for the manifest,
    /// so whatever restores the manifest loses them.
    struct StandDown {
        let hikeID: UUID
        let foldedKeys: [String]
    }

    /// Called just before something the store may refuse takes this hike's
    /// tiles away: the hike itself in ``HikeDeletion``, its saved map in
    /// ``StoredTileDeletion``. Waiting for the selection to change would leave
    /// the tiles saved since the last drain on disk with no hike claiming them.
    ///
    /// - Returns: what ``restoreAfterRefusal(_:for:)`` needs, or `nil` when
    ///   this hike wasn't the one auto-saving.
    func standDown(for hike: Hike) -> StandDown? {
        guard activeHike?.id == hike.id else { return nil }
        return StandDown(
            hikeID: hike.id,
            foldedKeys: deactivate(flushWhileSuspended: true)
        )
    }

    /// Stands auto-save down for the deletion of a hike's saved map, and keeps
    /// it down until the map selects a hike anew or the hiker moves the switch.
    /// The hike is still selected, so the next announcement would otherwise
    /// start saving again the map just deleted, and a tile claimed while the
    /// deletion's plan is spent would be claimed and then deleted.
    ///
    /// Held whether or not the hike was being saved for, because a map that
    /// draws tiles may come on a moment later.
    ///
    /// - Returns: what ``releaseHold(on:restoring:)`` needs if the store
    ///   refuses.
    func holdDown(_ hike: Hike) -> StandDown? {
        if selectedHike?.id == hike.id { heldHikeID = hike.id }
        return standDown(for: hike)
    }

    /// Undoes ``holdDown(_:)`` for a deletion the store refused.
    func releaseHold(on hike: Hike, restoring standDown: StandDown?) {
        if heldHikeID == hike.id { heldHikeID = nil }
        if let standDown { restoreAfterRefusal(standDown, for: hike) }
    }

    /// Puts auto-save back on a hike whose deletion the store refused, of the
    /// hike or of its saved tiles.
    ///
    /// The folded keys go back where the manifest lacks them:
    /// ``StoredTileDeletion`` restores the one it read before the fold, while
    /// ``HikeDeletion`` leaves the fold in it. And the selection never changed,
    /// so nothing else would arm the controller again.
    func restoreAfterRefusal(_ standDown: StandDown, for hike: Hike) {
        guard standDown.hikeID == hike.id else { return }
        let held = Set(hike.autoSavedTileKeys)
        hike.autoSavedTileKeys.append(contentsOf: standDown.foldedKeys.filter { !held.contains($0) })
        // The path a re-selection takes, so eligibility and a suspended scene
        // are answered as they are there.
        announce(hike)
    }

    private func applySelection(_ hike: Hike?) {
        guard let hike else {
            deactivate()
            return
        }
        activate(hike)
    }

    private func activate(_ hike: Hike) {
        let line = lines.read(of: hike)
        if activeHike?.id == hike.id {
            // Re-selecting the active hike must not rebuild its corridor, which
            // is route-sized work. It must still have the store accept claims:
            // a selection deferred while the scene was inactive resolves
            // through here.
            if !isSuspended {
                store.resumePersisting(for: hike.id)
            }
            guard line !== activeLine else { return }
            // The line may have been edited, and the corridor must follow it.
            // It may also have been written back as it was, so the corridor
            // stays up until the new line is compared with the one it was built
            // from.
            cancelPendingActivation()
        } else {
            // First, because `beginActiveHike` replaces the store's state,
            // pending keys included, and those tiles are already on disk.
            flushPendingKeys()
            cancelPendingActivation()
            activeHike = hike
            corridorLine = nil
            store.beginActiveHike(
                id: hike.id,
                knownKeys: Set(hike.autoSavedTileKeys),
                acceptsNewClaims: !isSuspended
            )
        }
        lineWrite = lines.watch(hike) { [weak self] write in self?.lineDidChange(write) }
        activeLine = line
        prepareCorridor(for: hike.id, line: line)
    }

    /// A line written under the active hike is announced as the hike again,
    /// which rebuilds the corridor only for a line that differs.
    ///
    /// Unless a selection is waiting for the scene: that one replaces this
    /// hike, which must not be put back in its place.
    private func lineDidChange(_ write: SelectedLine.Write) {
        guard write === lineWrite, let hike = activeHike, !hasDeferredSelectionChange else { return }
        announce(hike)
    }

    /// What a corridor build came back with.
    nonisolated private enum PreparedCorridor: Sendable {
        case corridor(TileCorridor)
        /// The line the installed corridor was built from, read again.
        case unchanged
        /// One point or none: no corridor worth the name.
        case tooShort
        /// The read failed, which says nothing about the line: *A read that
        /// fails* in `SelectedLine.swift`.
        case unread
    }

    /// Reads `line`, builds its corridor off the main actor and hands it to the
    /// store, unless a newer activation has superseded it. Cancelling is all
    /// that stops a superseded build, so call this only after
    /// ``cancelPendingActivation()``.
    ///
    /// A line too short for a corridor stands the hike down. A read that failed
    /// stands nothing down: the corridor up stays, and the watch hears the line
    /// when it is read.
    private func prepareCorridor(for hikeID: UUID, line: SelectedLine.Read) {
        let installed = corridorLine
        activationTask = Task(priority: .utility) { [weak self] in
            let prepared: PreparedCorridor
            do throws(CancellationError) {
                prepared = try await Self.preparedCorridor(for: line, unlessBuiltFrom: installed)
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  activeHike?.id == hikeID else { return }
            switch prepared {
            case .tooShort:
                standDownShortLine()
                return
            case .unread:
                return
            case .unchanged:
                break
            case let .corridor(corridor):
                store.updateCorridor(corridor, for: hikeID)
            }
            corridorLine = line
            activationTask = nil
        }
    }

    /// Lets go of a hike whose line is too short for a corridor, once the scene
    /// is active, unless a waiting selection will replace it anyway.
    private func standDownShortLine() {
        guard isSuspended else {
            deactivate()
            return
        }
        guard !hasDeferredSelectionChange else { return }
        deferredHike = nil
        hasDeferredSelectionChange = true
    }

    /// Compares the line with the one the installed corridor was built from,
    /// and otherwise builds its corridor: route-sized work either way, so
    /// `@concurrent`, which also keeps it inside `activationTask` for
    /// ``cancelPendingActivation()`` to stop.
    @concurrent
    private static func preparedCorridor(
        for line: SelectedLine.Read,
        unlessBuiltFrom installed: SelectedLine.Read?
    ) async throws(CancellationError) -> PreparedCorridor {
        assertOffMainThread(
            "Auto-save route preparation must stay off the main thread"
        )
        let route = await line.route
        guard route.count > 1 else { return await line.failed ? .unread : .tooShort }
        if let installed, await installed.route == route { return .unchanged }
        guard !Task.isCancelled else { throw CancellationError() }
        let coordinates = try route.clCoordinates()
        guard !Task.isCancelled else { throw CancellationError() }
        return .corridor(TileCorridor(
            route: coordinates,
            bufferMeters: AutoSaveTileStore.corridorBufferMeters
        ))
    }

    /// - Returns: the keys folded into the outgoing hike's manifest.
    @discardableResult private func deactivate(flushWhileSuspended: Bool = false) -> [String] {
        // First, because `clearActiveHike` drops the pending set, the only
        // record of the newest saves.
        let folded = flushWhileSuspended
            ? flushPendingKeysIgnoringSuspension()
            : flushPendingKeys()
        cancelPendingActivation()
        activeHike = nil
        activeLine = nil
        corridorLine = nil
        lineWrite = nil
        store.clearActiveHike()
        return folded
    }

    private func cancelPendingActivation() {
        activationTask?.cancel()
        activationTask = nil
    }

    /// Test hook: waits for the selected hike's corridor.
    func waitForActivation() async {
        await activationTask?.value
    }

    /// Folds tiles saved since the last pass into the active hike's manifest.
    /// Call it before any code that reads manifests to decide which tiles are
    /// spoken for: until it runs, the newest tiles are on disk with nothing
    /// pointing at them.
    ///
    /// - Returns: what it folded, so that a refused deletion can put it back.
    @discardableResult func flushPendingKeys() -> [String] {
        guard !isSuspended else { return [] }
        return flushPendingKeysIgnoringSuspension()
    }

    @discardableResult private func flushPendingKeysIgnoringSuspension() -> [String] {
        guard let hike = activeHike else { return [] }
        let newKeys = Array(store.drainPendingKeys(for: hike.id))
        guard !newKeys.isEmpty else { return [] }
        hike.autoSavedTileKeys.append(contentsOf: newKeys)
        return newKeys
    }
}
