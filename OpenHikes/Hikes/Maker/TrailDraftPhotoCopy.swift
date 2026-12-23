//
//  TrailDraftPhotoCopy.swift
//  OpenHikes
//
//  The Commons photographs a drawn trail's save copies into the hike, and
//  what that copy missed.
//
//  A save does not wait for its photographs, so the maker that started the
//  copy is gone when it finishes. This holds what was missed, with its files,
//  on the app model, which outlives every screen. The map screen's alert
//  offers *Try Again*, which copies only what is still missing, or *Skip*,
//  which deletes the files (`TrailDraftPhotoCopyAlert.swift`).
//

import DequeModule
import Foundation
import Observation
import OpenHikesData
import SwiftData

@MainActor
@Observable
final class TrailDraftPhotoCopy {
    /// Photographs a save could not copy into its hike.
    struct Missed: Identifiable {
        let id = UUID()
        let hike: Hike
        /// Its name when the copy finished, so that the alert never reads a
        /// hike that has been deleted under it.
        let hikeTitle: String
        let photos: TrailDraftPhotoHandOff
    }

    /// What the alert offers again, or `nil` the rest of the time.
    private(set) var missed: Missed?

    /// Trails missed while the alert was answering an earlier one, oldest
    /// first. A retry that misses again keeps the alert and does not join the
    /// back.
    @ObservationIgnored private var pending: Deque<Missed> = []
    @ObservationIgnored private var tail: Task<Void, Never>?
    private var isRetrying = false
    @ObservationIgnored private let store: HikePhotoStore
    @ObservationIgnored private let save: (ModelContext) throws -> Void

    /// - Parameter store: a suite passes one that refuses.
    /// - Parameter save: a suite passes one that throws.
    init(
        store: HikePhotoStore = .shared,
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) {
        self.store = store
        self.save = save
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Copies the photographs in `found` that `route` passes onto `hike`, and
    /// holds whatever it misses for the alert. Answers the task so that a suite
    /// can wait on it.
    ///
    /// Attempts run in order, retries included: two for the same hike must not
    /// both pass its duplicate check before either has committed the
    /// photograph.
    @discardableResult func attach(
        _ found: TrailDraftPhotoHandOff,
        along route: [RouteCoordinate],
        to hike: Hike
    ) -> Task<Void, Never> {
        enqueue {
            guard let handOff = await found.placed(along: route),
                  let failed = await self.copy(handOff, to: hike)
            else { return }
            // Each trail keeps its sources until the hiker answers it: a later
            // save does not abandon the earlier one's.
            self.pending.append(failed)
            self.showNext()
        }
    }

    /// Copies the missed photographs again. Whatever is still missed comes back
    /// as a new alert.
    @discardableResult func retry() -> Task<Void, Never>? {
        guard let missed, !isRetrying else { return nil }
        isRetrying = true
        return enqueue {
            self.missed = await self.copy(missed.photos, to: missed.hike)
            self.showNext()
            self.isRetrying = false
        }
    }

    /// Lets the missed photographs go, and their files with them.
    func skip() {
        guard let missed, !isRetrying else { return }
        self.missed = nil
        missed.photos.discard()
        showNext()
    }

    private func showNext() {
        // `Missed` is not `Equatable`, so every write to `missed` reaches its
        // observers: write only a trail that is there to show.
        guard missed == nil, let next = pending.popFirst() else { return }
        missed = next
    }

    private func copy(_ handOff: TrailDraftPhotoHandOff, to hike: Hike) async -> Missed? {
        guard let left = await handOff.attach(
            to: hike,
            store: store,
            save: save
        ) else { return nil }
        return Missed(hike: hike, hikeTitle: hike.title, photos: left)
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = tail
        let next = Task {
            await previous?.value
            await operation()
        }
        tail = next
        return next
    }

    /// A retry hides the alert while keeping its sources. Only the alert's own
    /// modifier reads this, so no enclosing screen observes it.
    var isShowing: Bool { missed != nil && !isRetrying }
}
