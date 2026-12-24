//
//  HikeListMetrics.swift
//  OpenHikes
//
//  The climb and descent a library is sorted by, kept beside each hike so that
//  a list in that order opens in it. ``LibraryLines`` adds them up in the read
//  it makes of a line, and hands them here at the end of a pass.
//
//  They are written through the main context, where the sidecar's other
//  writers live. A second writing context cannot see a first tile claim still
//  pending there, and would insert a second sidecar whose empty claims hide the
//  real ones.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData

nonisolated enum HikeListMetrics {
    /// What a line climbs and descends, or neither: a line with no heights is
    /// not a flat one.
    struct Relief: Equatable, Sendable {
        let climbMeters: Double?
        let descentMeters: Double?

        /// ``ElevationAccumulator``, and never a sum of `max(delta, 0)`, which
        /// adds up sensor noise forever and would sort a flat, noisy track
        /// above a mountain day. The figure is then the one the hike's own
        /// screen draws.
        init(of route: [RouteCoordinate]) {
            var totals = ElevationAccumulator()
            for point in route { totals.record(point) }
            climbMeters = totals.hasChange ? totals.gainMeters : nil
            descentMeters = totals.hasChange ? totals.lossMeters : nil
        }

        /// What is stored, which for a hike with no sidecar is neither.
        init(storedIn state: HikeLocalState?) {
            climbMeters = state?.climbMeters
            descentMeters = state?.descentMeters
        }
    }

    /// The figures of `found` that are not the stored ones: at most launches
    /// none, and then the main actor has nothing to look up.
    @concurrent
    static func changed(
        among found: [UUID: Relief],
        in container: ModelContainer
    ) async throws -> [UUID: Relief] {
        let context = ModelContext(container)
        let states = try HikeLocalState.fetchExisting(among: Set(found.keys), in: context)
        return found.filter { $0.value != Relief(storedIn: states[$0.key]) }
    }

    /// Writes the figures beside their hikes, and answers whether any changed.
    /// Throws when the store refuses them, with this publication undone and
    /// nothing else: the context also holds the hiker's own edits, which a
    /// rollback would discard.
    @MainActor
    @discardableResult static func cacheElevation(
        _ found: [UUID: Relief],
        in container: ModelContainer,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) throws -> Bool {
        guard !found.isEmpty else { return false }
        let context = container.mainContext
        // One fetch of each for them all: the first pass over a library that
        // has no figures yet writes every hike's.
        let hikeIDs = Set(found.keys)
        let hikes = try context.fetch(FetchDescriptor<Hike>(predicate: #Predicate { hikeIDs.contains($0.id) }))
        // By id, never by row: mirroring allows two rows of one id, and each
        // would be given a sidecar.
        let present = Set(hikes.lazy.filter { !$0.isDeleted }.map(\.id))
        let states = try HikeLocalState.fetchExisting(among: hikeIDs, in: context)
        var changes: [CacheChange] = []
        do {
            for (hikeID, relief) in found where present.contains(hikeID) {
                let existing = states[hikeID]
                guard relief != Relief(storedIn: existing) else { continue }
                let state = existing ?? HikeLocalState(hikeID: hikeID)
                if existing == nil { context.insert(state) }
                changes.append(CacheChange(state: state, inserted: existing == nil))
                state.climbMeters = relief.climbMeters
                state.descentMeters = relief.descentMeters
            }
            guard !changes.isEmpty else { return false }
            try save(context)
            return true
        } catch {
            for change in changes.reversed() { change.undo(in: context) }
            throw error
        }
    }

    @MainActor
    private struct CacheChange {
        let state: HikeLocalState
        let inserted: Bool
        let before: Relief

        init(state: HikeLocalState, inserted: Bool) {
            self.state = state
            self.inserted = inserted
            before = Relief(storedIn: state)
        }

        func undo(in context: ModelContext) {
            if inserted {
                context.delete(state)
            } else {
                state.climbMeters = before.climbMeters
                state.descentMeters = before.descentMeters
            }
        }
    }
}
