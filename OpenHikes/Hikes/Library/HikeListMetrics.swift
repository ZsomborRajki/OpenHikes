//
//  HikeListMetrics.swift
//  OpenHikes
//
//  The climb and descent a library is sorted by, measured once per line, off
//  the main actor, and cached beside each hike with a fingerprint of the line
//  they are of. A body must never measure: that walks every point of a route.
//
//  They are published through the main context, where the sidecar's other
//  writers live. A second writing context cannot see a first tile claim still
//  pending there, and would insert a second sidecar whose empty claims hide the
//  real ones.
//
//  Noticing a new line is the list's task's:
//  `HikeListMetrics+Observation.swift`.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

nonisolated enum HikeListMetrics {
    private static let logger = Logger(subsystem: "OpenHikes", category: "HikeListMetrics")

    struct ElevationMeasurement: Sendable {
        let hikeID: UUID
        let climbMeters: Double?
        let descentMeters: Double?
        let revision: String
    }

    /// What measuring listed lines found. A fetch that failed says nothing
    /// about the line, so the list's task keeps that hike due.
    struct ElevationMeasurements: Sendable {
        /// One for each hike whose cached figures are not its line's.
        var figures: [ElevationMeasurement] = []
        /// The hikes a fetch failed for: the row's, or its cached figures' when
        /// the line needed them.
        var failed: Set<UUID> = []

        /// `measuring` answers `nil` when there is nothing to publish. Apart
        /// from the fetches so that a suite can fail one, which a real store
        /// does not do on demand.
        mutating func record(_ hikeID: UUID, measuring: () throws -> ElevationMeasurement?) {
            do {
                if let measurement = try measuring() { figures.append(measurement) }
            } catch {
                HikeListMetrics.logger.error(
                    "Could not read a listed hike or its figures: \(error.localizedDescription, privacy: .public)"
                )
                failed.insert(hikeID)
            }
        }
    }

    /// Reads and measures routes without writing any sidecar. A cancelled
    /// measurement leaves the rest out.
    @concurrent
    static func measureElevation(
        for hikeIDs: [UUID],
        in container: ModelContainer
    ) async -> ElevationMeasurements {
        var measured = ElevationMeasurements()
        guard !hikeIDs.isEmpty else { return measured }
        let context = ModelContext(container)
        for hikeID in hikeIDs {
            guard !Task.isCancelled else { break }
            measured.record(hikeID) {
                guard let hike = try hike(hikeID, in: context) else { return nil }
                return try measurement(for: hikeID, route: hike.route) {
                    try HikeLocalState.fetchExisting(for: hikeID, in: context)
                }
            }
        }
        return measured
    }

    /// What `route` measures, or `nil` when the figures `cached` fetches are
    /// already its own. A line with usable heights is measured even when that
    /// fetch fails. Only a line without them throws the failure, because only
    /// the cached figures say whether old ones must be cleared.
    static func measurement(
        for hikeID: UUID,
        route: [RouteCoordinate],
        cached: () throws -> HikeLocalState?
    ) throws -> ElevationMeasurement? {
        let revision = elevationRevision(of: route)
        let fetched = Result(catching: cached)
        let state = try? fetched.get()
        if state?.elevationRouteRevision == revision, state?.climbMeters != nil, state?.descentMeters != nil {
            return nil
        }
        let totals = elevationTotals(of: route)
        if !totals.hasChange {
            // A missing height is not a flat route. An obsolete figure must
            // still be cleared; an unmeasured route needs no new sidecar.
            let cachedState = try fetched.get()
            guard cachedState?.climbMeters != nil || cachedState?.descentMeters != nil else { return nil }
        }
        return ElevationMeasurement(
            hikeID: hikeID,
            climbMeters: totals.hasChange ? totals.gainMeters : nil,
            descentMeters: totals.hasChange ? totals.lossMeters : nil,
            revision: revision
        )
    }

    /// Stable across launches, unlike Swift's randomized `Hasher`. Heights and
    /// pauses are in it, because both change the climb, and a missing height is
    /// not a measured zero.
    private static func elevationRevision(of route: [RouteCoordinate]) -> String {
        var hasher = StableHasher()
        for point in route {
            hasher.combine(point.latitude)
            hasher.combine(point.longitude)
            if let height = point.elevation {
                hasher.combine("height")
                hasher.combine(height)
            } else {
                hasher.combine("missing")
            }
            hasher.combine(point.isPauseBoundary ? "pause" : "walk")
        }
        return String(hasher.value, radix: 16)
    }

    /// Writes the figures beside their hikes, and answers whether any changed.
    ///
    /// It reads no route: comparing each line with this context's copy would
    /// decode the library on the main actor, and keep it there. Figures of a
    /// line already replaced carry that line's fingerprint, so the next
    /// validation measures again.
    @MainActor
    @discardableResult static func cacheElevation(
        _ measurements: [ElevationMeasurement],
        in container: ModelContainer,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        let context = container.mainContext
        var changes: [CacheChange] = []
        for measurement in measurements {
            guard let hike = try? hike(measurement.hikeID, in: context), !hike.isDeleted else { continue }
            do {
                let existing = try HikeLocalState.fetchExisting(for: hike.id, in: context)
                if let existing,
                   existing.elevationRouteRevision == measurement.revision,
                   existing.climbMeters == measurement.climbMeters,
                   existing.descentMeters == measurement.descentMeters { continue }
                let state = existing ?? HikeLocalState(hikeID: hike.id)
                if existing == nil { context.insert(state) }
                changes.append(CacheChange(state: state, inserted: existing == nil))
                state.climbMeters = measurement.climbMeters
                state.descentMeters = measurement.descentMeters
                state.elevationRouteRevision = measurement.revision
            } catch {
                Self.logger.error("Hike elevation cache lookup failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard !changes.isEmpty else { return false }
        do {
            try save(context)
        } catch {
            // This context also owns user edits. Undo only this publication;
            // rolling the context back would discard unrelated pending work.
            for change in changes.reversed() { change.undo(in: context) }
            Self.logger.error(
                "Hike elevation totals could not be cached: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
        return true
    }

    @MainActor
    private struct CacheChange {
        let state: HikeLocalState
        let inserted: Bool
        let climbMeters: Double?
        let descentMeters: Double?
        let revision: String?

        init(state: HikeLocalState, inserted: Bool) {
            self.state = state
            self.inserted = inserted
            climbMeters = state.climbMeters
            descentMeters = state.descentMeters
            revision = state.elevationRouteRevision
        }

        func undo(in context: ModelContext) {
            if inserted {
                context.delete(state)
            } else {
                state.climbMeters = climbMeters
                state.descentMeters = descentMeters
                state.elevationRouteRevision = revision
            }
        }
    }

    private static func hike(_ hikeID: UUID, in context: ModelContext) throws -> Hike? {
        var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// ``ElevationAccumulator``, and never a sum of `max(delta, 0)`, which adds
    /// up sensor noise forever and would sort a flat, noisy track above a
    /// mountain day. The figure is then the one the hike's own screen draws.
    private static func elevationTotals(of route: [RouteCoordinate]) -> ElevationAccumulator {
        var accumulator = ElevationAccumulator()
        for coordinate in route { accumulator.record(coordinate) }
        return accumulator
    }
}
