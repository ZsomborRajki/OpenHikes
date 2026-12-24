//
//  TrailWalkSession+Deletion.swift
//  OpenHikes
//
//  Ends a walk whose hike was deleted on another device.
//
//  A deletion by another context, as iCloud's import makes one, never reaches
//  the `Hike` the walk holds: ``Hike/isAttached`` goes on saying yes. So the
//  store is asked for the row: as the walk is taken up, at every save of the
//  hike's store after that (`StoreSaves.swift`), when a look at the walked line
//  comes back with none, as another trail's screen names the walk that keeps
//  it from being walked, and as the walk ends. A read that fails says nothing
//  about the row, and leaves the walk to the next of those.
//

import Foundation
import OpenHikesData
import os
import SwiftData

struct WalkedHikeWatch {
    /// Held for as long as the walk is: letting go of it ends the watch.
    var saves: StoreSaves?
    /// The rows found gone, with their hikes' ids. Their screens can still be
    /// up, asking to walk them.
    var gone: [PersistentIdentifier: UUID] = [:]
    /// How the row is asked for, for a suite to fail.
    var fetch: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike? = SelectedLine.fetchHike
}

extension TrailWalkSession {
    nonisolated private static let deletionLogger = Logger(subsystem: "OpenHikes", category: "TrailWalk")

    func watchForDeletion(of hike: Hike) {
        let saves = StoreSaves(in: context.container, store: hike.persistentModelID.storeIdentifier)
        hikeWatch.saves = saves
        // The stream alone, so that nothing but the session holds the saves.
        let changes = saves.changes
        Task { [weak self] in
            for await _ in changes { await self?.discardWalkIfHikeGone() }
        }
    }

    /// Whether `hike` was deleted: in this context, or by another as far as a
    /// walk along it has found out.
    func isGone(_ hike: Hike) -> Bool {
        !hike.isAttached || hikeWatch.gone[hike.persistentModelID] != nil
    }

    /// Ends the walk under way if the store no longer holds its hike.
    func discardWalkIfHikeGone() async {
        guard let walk = walkIdentity, let row = walkedRow,
              await Self.findsNone(of: row, in: context.container, fetching: hikeWatch.fetch),
              walkIdentity == walk
        else { return }
        discardWalk(ofGoneRow: row)
    }

    /// The same for a walk that is ending, answered before it goes on: the
    /// store takes a `HikeWalk` of a hike it no longer holds and keeps none, so
    /// the End would say it had saved one.
    ///
    /// - Returns: whether the walk was discarded.
    func discardEndingWalkIfHikeGone() -> Bool {
        guard let row = walkedRow, Self.isMissing(row, in: context.container, fetching: hikeWatch.fetch)
        else { return false }
        discardWalk(ofGoneRow: row)
        return true
    }

    /// `nil` for a hike never saved, which has no row to miss.
    private var walkedRow: PersistentIdentifier? {
        guard let row = walkedHike?.persistentModelID, row.storeIdentifier != nil else { return nil }
        return row
    }

    @concurrent
    nonisolated private static func findsNone(
        of row: PersistentIdentifier,
        in container: ModelContainer,
        fetching fetch: @Sendable (ModelContext, PersistentIdentifier) throws -> Hike?
    ) async -> Bool {
        isMissing(row, in: container, fetching: fetch)
    }

    nonisolated private static func isMissing(
        _ row: PersistentIdentifier,
        in container: ModelContainer,
        fetching fetch: (ModelContext, PersistentIdentifier) throws -> Hike?
    ) -> Bool {
        do {
            return try fetch(ModelContext(container), row) == nil
        } catch {
            deletionLogger.error("Could not look for the walked hike: \(error.publicLogText, privacy: .public)")
            return false
        }
    }
}
