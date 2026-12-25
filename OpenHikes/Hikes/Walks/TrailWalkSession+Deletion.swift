//
//  TrailWalkSession+Deletion.swift
//  OpenHikes
//
//  Ends a walk whose hike was deleted on another device.
//
//  The store is asked for the row (`StoredHikeRow.swift`): as the walk is taken
//  up, at every save of the hike's store after that (`StoreSaves.swift`), when
//  a look at the walked line comes back with none, as another trail's screen
//  names the walk that keeps it from being walked, and as the walk ends. A read
//  that fails leaves the walk to the next of those.
//

import Foundation
import OpenHikesData
import SwiftData

struct WalkedHikeWatch {
    /// Held for as long as the walk is: letting go of it ends the watch.
    var saves: StoreSaves?
    /// The walked hikes that were deleted. The screen of one can still be up,
    /// matching fixes.
    var goneHikeIDs: Set<UUID> = []
    var fetch: StoredHikeRow.Fetching = SelectedLine.fetchHike
}

extension TrailWalkSession {
    func watchForDeletion(of hike: Hike) {
        let saves = StoreSaves(in: context.container, store: hike.persistentModelID.storeIdentifier)
        hikeWatch.saves = saves
        // The stream alone, so that nothing but the session holds the saves.
        let changes = saves.changes
        Task { [weak self] in
            for await _ in changes { await self?.discardWalkIfHikeGone() }
        }
    }

    /// Ends the walk under way if the store no longer holds its hike.
    func discardWalkIfHikeGone() async {
        let current = adoption
        guard let row = walkedRow,
              await StoredHikeRow.lookOffMain(for: row, in: context.container, fetching: hikeWatch.fetch) == .gone,
              current == adoption
        else { return }
        discardWalkOfGoneHike()
    }

    /// The same for a walk that is ending, answered before it goes on: the
    /// store takes a `HikeWalk` of a hike it no longer holds and keeps none, so
    /// the End would say it had saved one.
    ///
    /// - Returns: whether the walk was discarded.
    func discardEndingWalkIfHikeGone() -> Bool {
        guard let row = walkedRow,
              StoredHikeRow.look(for: row, in: context.container, fetching: hikeWatch.fetch) == .gone
        else { return false }
        discardWalkOfGoneHike()
        return true
    }

    private func discardWalkOfGoneHike() {
        walkedHike?.noteDeletedElsewhere()
        guard let hikeID = record?.hikeID else { return }
        discardWalk(forDeletedHike: hikeID)
        // The app itself looks for the selected hike alone, which can be another.
        tracker?.letGo(ofDeletedHike: hikeID)
    }

    /// Keep using the row the walk came from even if another local row has
    /// the same hike ID.
    var storedWalk: TrailWalkRecord? {
        get {
            if let adoptedState { return adoptedState.walkInProgress }
            return walkedHike?.walkInProgress
        }
        set {
            if let adoptedState { adoptedState.walkInProgress = newValue } else {
                walkedHike?.walkInProgress = newValue
            }
        }
    }

    func keepLatestProgress(of walk: TrailWalkRecord) -> Bool {
        do {
            // A local deletion takes the sidecar with it. Never recreate it.
            guard let state = try adoptedState ?? HikeLocalState.fetchExisting(for: walk.hikeID, in: context),
                  state.modelContext != nil, !state.isDeleted else { return true }
            return setAside(walk, in: state)
        } catch {
            return false
        }
    }

    /// A missing hike can be passed over for another walk. Stop the clock at
    /// the last match so that the two walks never count the same time.
    func setAside(_ walk: TrailWalkRecord, in state: HikeLocalState) -> Bool {
        var kept = walk
        if kept.phase == .following, !kept.isStale(at: clock()) {
            kept.pause(at: kept.lastActivityAt)
            kept.setAsideAt = kept.lastActivityAt
        }
        let previous = state.walkInProgress
        guard previous != kept else { return true }
        state.walkInProgress = kept
        guard save(reason: "keeping a missing hike’s walk") else {
            state.walkInProgress = previous
            return false
        }
        return true
    }

    /// `nil` for a hike never saved, which has no row to miss.
    private var walkedRow: PersistentIdentifier? {
        guard let row = walkedHike?.persistentModelID, row.storeIdentifier != nil else { return nil }
        return row
    }
}
