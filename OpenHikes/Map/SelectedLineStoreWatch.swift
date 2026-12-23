//
//  SelectedLineStoreWatch.swift
//  OpenHikes
//
//  Notices that another context saved the selected hike, such as an edit
//  mirrored in from the hiker's other device, and has the selection's readers
//  look at its line again. Observation cannot: such a save moves no
//  `Hike.lineRevision`, and with no live `@Query` it does not reach the main
//  context's copy at all.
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
        var token: DefaultHistoryToken?
    }

    private let making: StoreHistoryCheck.Making
    private let lineMayHaveChanged: () -> Void
    private let filter = StoreFilter()
    /// Removed by the `isolated deinit` below, which hops back to the main actor.
    private var observer: (any NSObjectProtocol)?
    private var followed: Followed?
    /// Identifies the current follow, so a check in flight for the one before is
    /// dropped when it lands.
    private var generation = 0
    /// A save arrived while a check was in flight: one more runs when it lands,
    /// however many arrived.
    private var checksAgain = false

    /// The check in flight, if any, and how many have landed. Readable so a suite
    /// can wait on the effect.
    private(set) var check: Task<Void, Never>?
    private(set) var completedChecks = 0
    /// How many remote changes got past the posting thread's filter. A seam: the
    /// check behind it drops the same ones, so a filter that let every store
    /// through would look like one that works.
    private(set) var deliveredChanges = 0
    var isSettled: Bool { check == nil && !checksAgain }

    /// How many remote changes of `storeID` the watch has finished with, dropped
    /// or acted on. A seam.
    func handledChanges(of storeID: String) -> Int { filter.handledCount(storeID) }

    /// - Parameter lineMayHaveChanged: Called once the followed hike's own copy
    ///   holds what the store does, after a save of its row.
    init(
        making: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer,
        lineMayHaveChanged: @escaping () -> Void
    ) {
        self.making = making
        self.lineMayHaveChanged = lineMayHaveChanged
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Follows `hike`, whose readers hold a line from a read that began at
    /// `since`. Checks at once, because a line saved elsewhere while nothing was
    /// followed has replaced nothing. A hike that is not saved yet has no store
    /// to watch.
    func follow(_ hike: Hike, since: Date) {
        guard let container = hike.modelContext?.container,
              let storeID = hike.persistentModelID.storeIdentifier else {
            stopFollowing()
            return
        }
        generation &+= 1
        followed = Followed(hike: hike, container: container, storeID: storeID, since: since, generation: generation)
        filter.admit(storeID)
        observeIfNeeded()
        startCheck()
    }

    /// Follows nothing, until the next ``follow(_:since:)``.
    func stopFollowing() {
        generation &+= 1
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
        guard observer == nil else { return }
        let admitted = filter
        observer = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: nil,
            queue: nil
        ) { [weak self] notification in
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
        let make = making
        check = Task { [weak self] in
            let answer = await make(request)
            self?.land(answer, generation: started)
        }
    }

    private func land(_ answer: StoreHistoryCheck.Answer, generation: Int) {
        check = nil
        completedChecks &+= 1
        if var current = followed, current.generation == generation {
            current.token = answer.token
            followed = current
            if !answer.savedRows.isEmpty { refresh(current.hike) }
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
            _ = try SelectedLine.fetchHike(context, hike.persistentModelID)
        } catch {
            Self.logger.error(
                "Could not refresh the selected hike: \(error.localizedDescription, privacy: .public)"
            )
            return
        }
        lineMayHaveChanged()
    }
}
