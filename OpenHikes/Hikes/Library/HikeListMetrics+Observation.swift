//
//  HikeListMetrics+Observation.swift
//  OpenHikes
//
//  Keeps a Hilliest list's figures true for as long as its task runs. The first
//  pass validates every listed hike. After that, only one whose line may have
//  changed: its line revision moved (a write through the main context), or the
//  store's history names its row (a save by any other context).
//
//  - Never watch `route`. Under the list's `@Query`, every save to the Hikes
//    store notifies every persisted property of every hike, changed or not, so
//    a rename would read every listed line again.
//  - Each pass asks what changed while it measured before it publishes. A hike
//    written or saved meanwhile is measured again, and its figures from the
//    line before are dropped.
//  - A hike whose fetch failed stays owed: the change that named it is spent,
//    so every wake measures it again until a fetch lands. Only its first
//    failure asks for a pass of its own, so a failure that lasts cannot spin.
//    `StoreSaves.swift` treats a look that cannot read history the same way.
//  - Routes are read in a context of their own and publication reads none, so
//    nothing here decodes a line on the main actor.
//

import Algorithms
import Foundation
import OpenHikesData
import SwiftData

nonisolated extension HikeListMetrics {
    /// How listed lines are read and measured, or a stand-in a suite counts and
    /// holds.
    typealias Measuring = @concurrent @Sendable ([UUID], ModelContainer) async -> ElevationMeasurements

    /// Keeps the figures of `hikes` true while the calling task runs. Returns
    /// at once under every order but Hilliest, the only one that reads them.
    /// `didChange` is called after a publication that changed a figure.
    @MainActor
    static func observeElevation(
        in hikes: [Hike],
        sortedBy sort: HikeListSort,
        container: ModelContainer,
        measuring: Measuring = HikeListMetrics.measureElevation,
        checking: @escaping StoreHistoryCheck.Making = StoreHistoryCheck.answer,
        didChange: @MainActor () -> Void
    ) async {
        guard sort == .hilliest, !hikes.isEmpty else { return }
        let lines = ListedLines(hikes, container: container, checking: checking)
        let listed = hikes.map(\.id)
        var due = listed
        var owed: Set<UUID> = []
        for await _ in lines.changes {
            // Whatever the wake was for. Only the first pass comes here with
            // hikes due already.
            if due.isEmpty { due = listed.filter(owed.contains) }
            repeat {
                var measured = ElevationMeasurements()
                if !due.isEmpty { measured = await measuring(due, container) }
                guard !Task.isCancelled else { return }
                let changed = await lines.changedSinceLastLook()
                guard !Task.isCancelled else { return }
                if cacheElevation(measured.figures.filter { !changed.contains($0.hikeID) }, in: container) {
                    didChange()
                }
                let firstFailures = measured.failed.subtracting(owed)
                owed.subtract(due)
                owed.formUnion(measured.failed)
                due = listed.filter { changed.contains($0) || firstFailures.contains($0) }
            } while !due.isEmpty
        }
    }

    /// What wakes a Hilliest list's task, and which listed hikes each wake is
    /// for.
    @MainActor
    private final class ListedLines {
        var changes: AsyncStream<Void> { saves.changes }
        private let hikes: [Hike]
        private let saves: StoreSaves
        /// Each listed hike's line revision when last read, in `hikes`' order.
        private var revisions: [Int] = []
        /// The hikes whose revision moved since the last look.
        private var written: Set<UUID> = []

        init(_ hikes: [Hike], container: ModelContainer, checking: @escaping StoreHistoryCheck.Making) {
            self.hikes = hikes
            // No store if none of them had been saved by then, which a list
            // never meets: the app saves every hike in the turn that inserts
            // it.
            saves = StoreSaves(
                in: container,
                store: hikes.firstNonNil(\.persistentModelID.storeIdentifier),
                checking: checking
            )
            revisions = trackLines()
        }

        /// Written through the main context, or their row saved by any.
        func changedSinceLastLook() async -> Set<UUID> {
            var changed = written
            written = []
            var ids: [PersistentIdentifier: UUID] = [:]
            for hike in hikes { ids[hike.persistentModelID] = hike.id }
            let saved = await saves.savedRows(among: Set(ids.keys))
            changed.formUnion(saved.compactMap { ids[$0] })
            return changed
        }

        /// Registers every listed hike's line revision, and answers what each
        /// reads now. The first write spends the registration.
        private func trackLines() -> [Int] {
            withObservationTracking {
                hikes.map(\.lineRevision)
            } onChange: { [weak self] in
                // Mid-write: the new revision can only be read once it has
                // landed.
                Task { @MainActor in self?.linesWereWritten() }
            }
        }

        private func linesWereWritten() {
            let current = trackLines()
            for (hike, (before, after)) in zip(hikes, zip(revisions, current)) where before != after {
                written.insert(hike.id)
            }
            revisions = current
            if !written.isEmpty { saves.wake() }
        }
    }
}
