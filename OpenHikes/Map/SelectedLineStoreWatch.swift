//
//  SelectedLineStoreWatch.swift
//  OpenHikes
//
//  Notices that another context saved the selected hike, or deleted it, as the
//  hiker's other device does through iCloud. Observation cannot: such a save
//  moves no `Hike.lineRevision`, and with no live `@Query` neither reaches the
//  main context's copy at all.
//
//  It listens to the store's remote-change notification, which is posted once
//  for every save by every context, CloudKit's import included, where
//  `ModelContext.didSave` is not. A save of the other store is dropped on the
//  thread that posted it, and one of the hike's own store costs a look at
//  history (`StoreHistoryCheck`).
//
//  A save of the hike's row costs a refresh: the hike is fetched where it
//  lives, so a later save there cannot write the old line back, and then
//  `SelectedLine.refresh()` compares the lines. Not while the hike holds
//  unsaved changes, which a fetch leaves in place, and whose save posts a
//  change of its own.
//
//  Do not name an author on the main context to leave its own saves out: what
//  mirroring's export makes of one is unknown.
//

import CoreData
import Foundation
import OpenHikesData
import os
import SwiftData
import Synchronization

@MainActor
final class SelectedLineStoreWatch {
    private static let logger = Logger(subsystem: "OpenHikes", category: "SelectedLine")

    /// The store of the hike being followed, readable on whatever thread posts a
    /// remote change, so a save of the other store is dropped there.
    nonisolated private final class StoreFilter: Sendable {
        private let storeID = Mutex<String?>(nil)
        /// How many remote changes of each store the watch has finished with. A
        /// seam: a suite asserting that a change was dropped waits on this.
        private let handled = Mutex<[String: Int]>([:])

        func admit(_ id: String?) { storeID.withLock { $0 = id } }

        func admits(_ id: String) -> Bool { storeID.withLock { $0 == id } }

        func didHandle(_ id: String) { handled.withLock { $0[id, default: 0] += 1 } }

        func handledCount(_ id: String) -> Int { handled.withLock { $0[id] ?? 0 } }
    }

    private struct Followed {
        let hike: Hike
        let container: ModelContainer
        let storeID: String
        let since: Date
        let generation: Int
        /// Read as the hike is taken up, not off a row that has gone.
        let hikeID: UUID
        var token: DefaultHistoryToken?
        /// Whether the store has yet to say that it holds the row. Asked once
        /// for each hike taken up, because a deletion made before ``since`` is
        /// in no history that is read.
        var owesLook = true
    }

    private let making: StoreHistoryCheck.Making
    private let fetch: StoredHikeRow.Fetching
    /// How a saved row is brought into the hike's own copy. A seam.
    private let bringIn: StoredHikeRow.Fetching
    /// What a deletion is told to, for ``ShownLine`` to hand to a watch of its
    /// own.
    let hikeIsGone: (UUID) -> Void
    private let lineMayHaveChanged: () -> Void
    private let filter = StoreFilter()
    private var observation: NotificationObservation?
    private var followed: Followed?
    /// Identifies the current follow, so a check in flight for the one before is
    /// dropped when it lands.
    private var generation = 0
    /// A save arrived while a check was in flight: one more runs when it lands,
    /// however many arrived.
    private var checksAgain = false
    /// Whether a saved row could not be brought into the hike, whose line and
    /// edit record can then be older than the store's. Every check tries again.
    private(set) var owesRow = false

    /// The check in flight, if any.
    private(set) var check: Task<Void, Never>?
    /// How many checks have landed. For the suites.
    private(set) var completedChecks = 0
    /// How many remote changes got past the posting thread's filter. A seam: the
    /// check behind it drops the same ones, so a filter that let every store
    /// through would look like one that works.
    private(set) var deliveredChanges = 0
    var isSettled: Bool { check == nil && !checksAgain }

    /// How many remote changes of `storeID` the watch has finished with, dropped
    /// or acted on. A seam.
    func handledChanges(of storeID: String) -> Int { filter.handledCount(storeID) }

    /// - Parameters:
    ///   - hikeIsGone: Called with the followed hike's id once the store was
    ///     found without its row. Nothing is followed by then.
    ///   - lineMayHaveChanged: Called after a save of the followed hike's row,
    ///     once the hike's own copy holds what the store does, or could not be
    ///     given it.
    init(
        making: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer,
        fetching: @escaping StoredHikeRow.Fetching = SelectedLine.fetchHike,
        bringingIn: @escaping StoredHikeRow.Fetching = SelectedLine.fetchHike,
        hikeIsGone: @escaping (UUID) -> Void = { _ in /* a line's reader has nothing to take down */ },
        lineMayHaveChanged: @escaping () -> Void
    ) {
        self.making = making
        fetch = fetching
        bringIn = bringingIn
        self.hikeIsGone = hikeIsGone
        self.lineMayHaveChanged = lineMayHaveChanged
    }

    /// Follows `hike`, whose readers hold a line from a read that began at
    /// `since`. Checks at once, because a line saved elsewhere while nothing was
    /// followed has replaced nothing. A hike that is not saved yet, or was
    /// deleted, has no row to watch.
    func follow(_ hike: Hike, since: Date) {
        guard hike.isAttached, let container = hike.modelContext?.container,
              let storeID = hike.persistentModelID.storeIdentifier else {
            stopFollowing()
            return
        }
        generation &+= 1
        owesRow = false
        followed = Followed(
            hike: hike, container: container, storeID: storeID, since: since, generation: generation, hikeID: hike.id
        )
        filter.admit(storeID)
        observeIfNeeded()
        startCheck()
    }

    /// Follows nothing, until the next ``follow(_:since:)``.
    func stopFollowing() {
        generation &+= 1
        owesRow = false
        followed = nil
        filter.admit(nil)
    }

    /// Whether `hike` is the hike followed now, for a screen that reads the
    /// selection's line only while it is its own: see ``ShownLine``.
    func follows(_ hike: Hike) -> Bool {
        followed?.hike === hike
    }

    /// Looks at the store now, for a caller about to act on the followed hike's
    /// line: another context's save can reach the hike through the list's query
    /// before its remote change has hopped here.
    func checkNow() {
        startCheck()
    }

    private func observeIfNeeded() {
        guard observation == nil else { return }
        let admitted = filter
        observation = NotificationObservation(.NSPersistentStoreRemoteChange) { [weak self] notification in
            // Any thread may post it, and `onMainActor` copes either way.
            guard let storeID = StoreHistoryCheck.storeID(of: notification) else { return }
            guard admitted.admits(storeID) else {
                admitted.didHandle(storeID)
                return
            }
            onMainActor { [weak self] in
                self?.storeDidChange(storeID)
                admitted.didHandle(storeID)
            }
        }
    }

    private func storeDidChange(_ storeID: String) {
        deliveredChanges &+= 1
        guard followed?.storeID == storeID else { return }
        startCheck()
    }

    private func startCheck() {
        guard check == nil else {
            checksAgain = true
            return
        }
        guard let followed else { return }
        let request = StoreHistoryCheck.Request(
            container: followed.container,
            rows: [followed.hike.persistentModelID],
            storeID: followed.storeID,
            since: followed.since,
            token: followed.token
        )
        let started = followed.generation
        let owesLook = followed.owesLook
        let make = making
        let find = fetch
        check = Task { [weak self] in
            let answer = await make(request)
            var found: StoredHikeRow?
            // Not for each save: a recording makes one every few seconds.
            if owesLook || !answer.deletedRows.isEmpty, let row = request.rows.first {
                found = await StoredHikeRow.lookOffMain(for: row, in: request.container, fetching: find)
            }
            self?.land(answer, found, generation: started)
        }
    }

    /// - Parameter found: `nil` when there was no reason to ask for the row.
    private func land(_ answer: StoreHistoryCheck.Answer, _ found: StoredHikeRow?, generation: Int) {
        check = nil
        completedChecks &+= 1
        if var current = followed, current.generation == generation {
            current.token = answer.token
            if let found { current.owesLook = found != .there }
            followed = current
            // A recording's draft is the recorder's, whatever its row.
            if found == .gone, !current.hike.isRecording {
                stopFollowing()
                current.hike.noteDeletedElsewhere()
                hikeIsGone(current.hikeID)
            } else if owesRow || !answer.savedRows.isEmpty {
                refresh(current.hike)
            }
        }
        if checksAgain {
            checksAgain = false
            startCheck()
        }
    }

    /// Brings the stored row into the hike's own copy, then has the readers look
    /// at its line, since the fetch is silent. Not while the hike holds unsaved
    /// changes: see the file header.
    private func refresh(_ hike: Hike) {
        guard !hike.hasChanges, let context = hike.modelContext else { return }
        do {
            // One that has gone since is for the check its deletion asks for.
            guard try bringIn(context, hike.persistentModelID) != nil else { return }
            owesRow = false
        } catch {
            owesRow = true
            Self.logger.error(
                "Could not refresh the selected hike: \(error.localizedDescription, privacy: .public)"
            )
        }
        // After a failure as well: the line is read in a context of its own.
        lineMayHaveChanged()
    }
}
