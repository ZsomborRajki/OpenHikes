//
//  WatchWalkImport.swift
//  OpenHikes
//
//  A walk recorded on the watch, becoming a hike here. An import like a GPX
//  file's, not a recording: the track is finished when it arrives.
//
//  Arriving twice is ordinary. A receipt lost on the way back leaves the watch
//  holding a walk it will offer again. ``HikeLocalState/watchSessionID`` is the
//  ledger that recognizes it, and a repeat sends another receipt. A check that
//  could not be made is not one that found nothing: the walk is refused, and
//  stays on the watch.
//
//  It can also arrive after a deletion, when the ledger's row has gone with its
//  hike. ``DeletedWatchWalk`` is what `HikeDeletion` leaves instead: the
//  arrival gets a receipt and no hike.
//
//  The track's figures win. The route is what this app measures everything else
//  from, so the distance is measured along it, and the watch's total only goes
//  to the log.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

enum WatchWalkImportFailure: LocalizedError, Equatable, Sendable {
    /// The store refused the write.
    case notSaved
    /// No leg walked: see ``WatchRecordedWalk/isWorthKeeping``. The watch
    /// refuses to send one of these, but an older watch build queued a fix, a
    /// pause and a fix as a walk, and its queue outlives the update.
    case tooShort

    var errorDescription: String? {
        switch self {
        case .notSaved: String(localized: "This hike couldn’t be saved.")
        case .tooShort: String(localized: "That hike was too short to keep.")
        }
    }
}

/// What one arrival did.
enum WatchWalkImportOutcome: Equatable, Sendable {
    case alreadyImported(UUID)
    /// An earlier arrival became a hike that the hiker has since deleted.
    case deleted
    case imported(ImportedWatchWalk)
    case refused(WatchWalkImportFailure)

    /// Whether the watch should be told it can let this walk go. Only a save
    /// this phone could not make keeps the walk there, because the next arrival
    /// may succeed. A walk too short to keep earns the receipt too: no retry
    /// can change it, and the watch would offer it forever.
    var deservesReceipt: Bool {
        switch self {
        case .alreadyImported, .deleted, .imported, .refused(.tooShort): true
        case .refused(.notSaved): false
        }
    }
}

/// A walk this arrival saved, handed on so that ``WatchWalkHealthExport`` need
/// not read the line back, which would decode all of it on the main actor.
nonisolated struct ImportedWatchWalk: Equatable, Sendable {
    let hikeID: UUID
    let route: [RouteCoordinate]
    /// Measured along ``route``.
    let distanceMeters: Double
    /// The line's filing as the workout the hike owes Health, made in the same
    /// save, or `nil` when it owes none: see *Owed until it lands* in
    /// `HikeWorkoutExport.swift`.
    let owedWorkoutFiling: UUID?
}

nonisolated enum WatchWalkImport {
    private static let logger = Logger(subsystem: "OpenHikes", category: "WatchWalk")

    /// Saves a walk from the watch, or says why it did not.
    ///
    /// - Parameter save: the commit, a seam so a suite can refuse it.
    /// - Parameter ledger: the reads that decide whether this walk is already
    ///   here, a seam for the same reason.
    /// - Parameter owingHealth: whether the walk is to be written to Health, so
    ///   its line is filed as owed in the save that keeps it.
    @concurrent
    static func store(
        _ walk: WatchRecordedWalk,
        in container: ModelContainer,
        owingHealth: Bool = false,
        ledger: Ledger = .store,
        save: @Sendable (ModelContext) throws -> Void = { try $0.save() }
    ) async -> WatchWalkImportOutcome {
        assertOffMainThread("Serializing a watch recording must stay off the main thread")
        // Before the ledger, so a walk with no leg is let go whatever it holds.
        guard walk.isWorthKeeping else { return .refused(.tooShort) }

        let context = ModelContext(container)
        let earlier: WatchWalkImportOutcome?
        do {
            earlier = try earlierArrival(of: walk.sessionID, in: context, ledger: ledger)
        } catch {
            // A read that failed says nothing about whether this walk is
            // already a hike, and saving it anyway could duplicate one.
            logger.error(
                """
                Could not check whether a walk from the watch was already saved: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return .refused(.notSaved)
        }
        if let earlier {
            logger.debug(
                "A walk from the watch arrived again: \(String(describing: earlier), privacy: .public)"
            )
            return earlier
        }

        let route = line(of: walk)
        // Skips the legs a pause opened: a hiker who paused at a saddle and
        // resumed at the hut did not walk the straight line between them.
        let measured = route.lengthMeters
        let hike = Hike(
            title: HikeTitle.watchRecording(trailName: walk.title, recordedAt: walk.startedAt),
            distanceMeters: measured,
            date: walk.startedAt,
            tintHex: Hike.randomTintHex(),
            route: route
        )
        context.insert(hike)
        insertRecordedWalk(of: walk, for: hike, route: route, length: measured, in: context)
        let owedWorkoutFiling: UUID?
        do {
            // The throwing lookup rather than the passthrough, which drops a
            // write whose lookup fails: a walk saved without its session is one
            // a lost receipt brings back as a second hike.
            let state = try HikeLocalState.forHike(hike.id, in: context)
            state.watchSessionID = walk.sessionID
            owedWorkoutFiling = owingHealth ? state.oweWorkout(of: route, distanceMeters: measured) : nil
            try save(context)
        } catch {
            logger.error(
                """
                A walk from the watch could not be saved: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return .refused(.notSaved)
        }
        logger.debug(
            """
            Kept a walk from the watch: \
            \(Int(measured), privacy: .public) m measured against \
            \(Int(walk.distanceMeters), privacy: .public) m reported
            """
        )
        return .imported(ImportedWatchWalk(
            hikeID: hike.id,
            route: route,
            distanceMeters: measured,
            owedWorkoutFiling: owedWorkoutFiling
        ))
    }

    private static func line(of walk: WatchRecordedWalk) -> [RouteCoordinate] {
        walk.fixes.map { fix in
            RouteCoordinate(
                latitude: fix.latitude,
                longitude: fix.longitude,
                elevation: fix.elevationMeters,
                timestamp: fix.timestamp,
                boundary: fix.resumesAfterPause ? .paused : nil
            )
        }
    }

    /// What an earlier arrival of this recording left, or `nil` when there was
    /// none. Throws when any read fails, because the caller inserts a new hike
    /// on `nil`. A sidecar can outlive its hike (``UnclaimedWait``), so the hike
    /// is looked up too, and every sidecar is asked: a walk that arrived while
    /// its hike was missing has two.
    private static func earlierArrival(
        of sessionID: UUID,
        in context: ModelContext,
        ledger: Ledger
    ) throws -> WatchWalkImportOutcome? {
        let recorded = try ledger.recordedHikeIDs(sessionID, context)
        if let hikeID = try recorded.first(where: { try ledger.hikeExists($0, context) }) {
            return .alreadyImported(hikeID)
        }
        return try ledger.wasDeleted(sessionID, context) ? .deleted : nil
    }

    /// The three reads behind ``earlierArrival(of:in:ledger:)``, a seam because
    /// nothing makes a `ModelContext` throw on demand.
    nonisolated struct Ledger: Sendable {
        /// The hikes the sidecars say a session became.
        var recordedHikeIDs: @Sendable (_ sessionID: UUID, ModelContext) throws -> [UUID]
        var hikeExists: @Sendable (_ hikeID: UUID, ModelContext) throws -> Bool
        /// Whether the hiker deleted the hike this session became.
        var wasDeleted: @Sendable (_ sessionID: UUID, ModelContext) throws -> Bool

        static let store = Self(
            recordedHikeIDs: { sessionID, context in
                let descriptor = FetchDescriptor<HikeLocalState>(
                    predicate: #Predicate { $0.watchSessionID == sessionID }
                )
                return try context.fetch(descriptor).map(\.hikeID)
            },
            hikeExists: { hikeID, context in
                var descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == hikeID })
                descriptor.fetchLimit = 1
                return try context.fetchCount(descriptor) > 0
            },
            wasDeleted: { sessionID, context in
                var descriptor = FetchDescriptor<DeletedWatchWalk>(
                    predicate: #Predicate { $0.sessionID == sessionID }
                )
                descriptor.fetchLimit = 1
                return try context.fetchCount(descriptor) > 0
            }
        )
    }

    /// Inserts the hike's own `.recorded` walk beside it, as a recording saved
    /// on the phone has. Inserted rather than saved, so the hike and its walk
    /// land in one `save` or neither does. Its active time is
    /// ``RouteTrim/recordedSeconds(of:)``, the figure a recording's own walk is
    /// measured by.
    private static func insertRecordedWalk(
        of walk: WatchRecordedWalk,
        for hike: Hike,
        route: [RouteCoordinate],
        length: Double,
        in context: ModelContext
    ) {
        let recorded = HikeWalk.recorded(
            hikeID: hike.id,
            startedAt: walk.startedAt,
            endedAt: walk.endedAt,
            activeSeconds: RouteTrim.recordedSeconds(of: route),
            routeLengthMeters: length,
            route: route
        )
        guard let recorded else { return }
        context.insert(recorded)
        recorded.hike = hike
    }
}
