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
        guard let walk = walkIdentity, let row = walkedRow,
              await StoredHikeRow.lookOffMain(for: row, in: context.container, fetching: hikeWatch.fetch) == .gone,
              walkIdentity == walk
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

    /// `nil` for a hike never saved, which has no row to miss.
    private var walkedRow: PersistentIdentifier? {
        guard let row = walkedHike?.persistentModelID, row.storeIdentifier != nil else { return nil }
        return row
    }
}
