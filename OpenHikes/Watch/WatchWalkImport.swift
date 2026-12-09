//
//  WatchWalkImport.swift
//  OpenHikes
//
//  A walk recorded on the watch, becoming a hike here.
//
//  ## Why this is an import and not a recording
//
//  Because by the time it reaches this phone it *is* a finished track, and the
//  app already knows what to do with one of those. `HikeRecorder` owns a
//  recording in progress: a live trace, a durable journal, crash recovery,
//  barometric fusion, a trail matcher and a review step for the legs the
//  matcher moved. None of that applies to a walk that ended an hour ago on
//  another device — there is nothing live to trace, no journal to recover, and
//  no matcher decision left for a hiker to review. What arrives is a route
//  with timestamps, which is exactly what ``HikeImport`` turns a GPX file into,
//  and this follows it deliberately: the same off-main write, the same commit
//  before anything is told there is a hike, the same refusal to hand back a
//  row that the store would not keep.
//
//  ## Arriving twice is ordinary
//
//  `transferUserInfo` guarantees delivery and says nothing about how many
//  times. A receipt lost on the way back to the watch leaves it holding a walk
//  it will offer again on the next connection, which is the behaviour that
//  makes the queue safe — so this has to recognise the second arrival rather
//  than merely hope for one. ``HikeLocalState/watchSessionID`` is the ledger,
//  and ``earlierArrival(of:in:ledger:)`` is the check; a repeat costs one
//  fetch and sends another receipt. A check that could not be made is not a
//  check that found nothing: the walk is refused, and stays on the watch.
//
//  ## Arriving after a deletion
//
//  The sidecar goes with its hike, so a hike the hiker deleted leaves nothing
//  for that ledger to find — and the watch, still waiting for a receipt, may
//  offer the walk again. ``DeletedWatchWalk`` is what `HikeDeletion` leaves
//  instead, and an arrival it names is answered ``WatchWalkImportOutcome/deleted``:
//  a receipt, so the watch lets go, and no hike, so a deletion stays one. It
//  is not `.imported`, so Health is not written to a second time either.
//
//  ## Whose figures win
//
//  The track's. The watch sends its own totals because they are what the hiker
//  was shown while walking, but the route is what this app measures everything
//  else from, and two numbers for one walk is how a hike comes to disagree
//  with its own elevation chart. So the distance is recomputed here the way
//  every other hike's is, and the watch's figure is used for nothing but the
//  log line that would explain a discrepancy.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

/// Why a walk from the watch did not become a hike.
enum WatchWalkImportFailure: LocalizedError, Equatable, Sendable {
    /// The store refused the write. Carries no diagnostic, for the reason
    /// ``HikeImportFailure/notSaved`` carries none.
    case notSaved
    /// No leg walked — see ``WatchRecordedWalk/isWorthKeeping``: one fix, or
    /// fixes with a pause between each, a place rather than a walk. The
    /// watch refuses to send one of these now, but a watch build from before
    /// #1973 queued a fix, a pause and a fix as a walk, and its queue
    /// outlives the update. No later arrival of the same walk can be longer,
    /// so this refusal earns the receipt — see
    /// ``WatchWalkImportOutcome/deservesReceipt``.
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
    /// Already here, from an earlier arrival of the same recording.
    case alreadyImported(UUID)
    /// An earlier arrival became a hike that the hiker has since deleted.
    /// Nothing is saved — see ``DeletedWatchWalk``.
    case deleted
    /// Saved now, with what it was saved as — see ``ImportedWatchWalk``.
    case imported(ImportedWatchWalk)
    case refused(WatchWalkImportFailure)

    /// Whether the watch should be told it can let this walk go.
    ///
    /// True for the first three, which is the point: a walk this phone
    /// already has, or has had and let go of, is a walk the watch is done
    /// with, and withholding the receipt would leave it offering the same
    /// transfer forever.
    ///
    /// True too for a walk too short to keep, which no retry can change. A
    /// watch build from before #1973 queues a fix, a pause and a fix, which
    /// this phone refuses (``WatchWalkImportFailure/tooShort``); without a
    /// receipt that watch would offer it on every connection and count it as
    /// waiting for good. The refusal comes before the ledger is read, so the
    /// same answer lets go of such a walk an earlier build of this app saved
    /// and whose receipt was lost: the hike it became stays as it is.
    ///
    /// Only a save this phone could not make keeps the walk on the watch,
    /// because the next arrival may well succeed.
    var deservesReceipt: Bool {
        switch self {
        case .alreadyImported, .deleted, .imported, .refused(.tooShort): true
        case .refused(.notSaved): false
        }
    }
}

/// A walk this arrival saved: the hike it became, and the line and distance
/// that hike was saved with.
///
/// Handed on so that ``WatchWalkHealthExport`` describes the walk without
/// reading it back. The line is external storage, and a read of it on the
/// main actor decodes all of it — see *Persistence and sync* in `AGENTS.md`.
nonisolated struct ImportedWatchWalk: Equatable, Sendable {
    let hikeID: UUID
    /// ``Hike/route`` as saved.
    let route: [RouteCoordinate]
    /// ``Hike/distanceMeters`` as saved: measured along ``route``, for the
    /// reason in this file's header.
    let distanceMeters: Double
    /// The line's filing as the workout the hike owes Health, made in the
    /// same save, or `nil` when it was saved owing none — see *Owed until it
    /// lands* in `HikeWorkoutExport.swift`.
    let owedWorkoutFiling: UUID?
}

nonisolated enum WatchWalkImport {
    private static let logger = Logger(subsystem: "OpenHikes", category: "WatchWalk")

    /// Saves a walk from the watch, or says why it did not.
    ///
    /// - Parameter save: the seam the commit goes through, so a suite can
    ///   refuse it — the same shape ``HikeImport/hike(from:into:save:)`` takes
    ///   its own. There is no sequence of taps that makes a store say no, and
    ///   this is the one failure whose whole point is what it does *not* leave
    ///   behind: an unsaved walk must keep its place on the watch's queue.
    /// - Parameter ledger: the two reads that decide whether this walk is
    ///   already here, as a seam for the same reason — see ``Ledger``.
    /// - Parameter owingHealth: whether the walk is to be written to Health,
    ///   so its line is filed as owed in the save that keeps it. The receipt
    ///   and the library's republish come before the export, and the process
    ///   can end there — see *Owed until it lands* in
    ///   `HikeWorkoutExport.swift`.
    @concurrent
    static func store(
        _ walk: WatchRecordedWalk,
        in container: ModelContainer,
        owingHealth: Bool = false,
        ledger: Ledger = .store,
        save: @Sendable (ModelContext) throws -> Void = { try $0.save() }
    ) async -> WatchWalkImportOutcome {
        assertOffMainThread("Serializing a watch recording must stay off the main thread")
        // Before the ledger: whatever it holds, a walk with no leg walked
        // saves nothing and is let go with a receipt — see `deservesReceipt`.
        guard walk.isWorthKeeping else { return .refused(.tooShort) }

        let context = ModelContext(container)
        let earlier: WatchWalkImportOutcome?
        do {
            earlier = try earlierArrival(of: walk.sessionID, in: context, ledger: ledger)
        } catch {
            // Not the same answer as "no match": a read that failed says
            // nothing about whether this walk is already a hike, and saving it
            // anyway is how a redelivery becomes a duplicate. Refused, so the
            // watch keeps it and offers it again.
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
        // The walk's length, summed along the saved line. Recomputed rather
        // than taken from the watch, for the reason in this file's header, and
        // skipping the legs a pause opened, which is the rule every sum along a
        // stored route keeps (`[RouteCoordinate].lengthMeters`): a hiker who
        // paused at a saddle and resumed at the hut did not walk the straight
        // line between them.
        let measured = route.lengthMeters
        let hike = Hike(
            title: HikeTitle.watchRecording(trailName: walk.title, recordedAt: walk.startedAt),
            distanceMeters: measured,
            date: walk.startedAt,
            tintHex: Hike.randomTintHex(),
            route: route
        )
        context.insert(hike)
        // The walk that drew the line, in the same save, as a recording on
        // the phone writes its own — see ``insertRecordedWalk(of:for:route:length:in:)``.
        insertRecordedWalk(of: walk, for: hike, route: route, length: measured, in: context)
        let owedWorkoutFiling: UUID?
        do {
            // Through the sidecar's throwing lookup rather than the
            // passthrough, which drops a write whose lookup fails: a walk
            // saved without its session is one a lost receipt brings back as
            // a second hike, so a failed lookup refuses the walk instead.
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

    /// The line `walk`'s fixes draw, as the hike saves it.
    private static func line(of walk: WatchRecordedWalk) -> [RouteCoordinate] {
        walk.fixes.map { fix in
            RouteCoordinate(
                latitude: fix.latitude,
                longitude: fix.longitude,
                elevation: fix.elevationMeters,
                timestamp: fix.timestamp,
                // A pause is the hiker's own decision to stop recording, so
                // the ground either side of it is not a lost signal. Carried
                // across from the watch as the boundary it already is on the
                // phone, which is what lets the map, the elevation profile and
                // the GPX export each decline to draw a line through it.
                boundary: fix.resumesAfterPause ? .paused : nil
            )
        }
    }

    /// What an earlier arrival of this recording left: the hike it became,
    /// a deletion of that hike, or `nil` when there was no earlier arrival.
    ///
    /// Throws rather than answering `nil` when any read fails, because the
    /// caller does something irreversible with `nil`: it inserts a new hike.
    /// The sidecar can outlive its hike for as long as a delete is in flight,
    /// so the row is resolved back to a real hike rather than trusted.
    private static func earlierArrival(
        of sessionID: UUID,
        in context: ModelContext,
        ledger: Ledger
    ) throws -> WatchWalkImportOutcome? {
        if let hikeID = try ledger.recordedHikeID(sessionID, context),
           try ledger.hikeExists(hikeID, context) {
            return .alreadyImported(hikeID)
        }
        return try ledger.wasDeleted(sessionID, context) ? .deleted : nil
    }

    /// The three reads behind ``earlierArrival(of:in:ledger:)``.
    ///
    /// A seam for the reason `save` is one: nothing makes a `ModelContext`
    /// throw on demand, and the failing read is the branch whose whole point
    /// is what it does *not* do — insert a second copy of a walk this phone
    /// may already have.
    nonisolated struct Ledger: Sendable {
        /// The hike the sidecar says a session became, if it says one did.
        ///
        /// A fetch on ``HikeLocalState`` rather than on `Hike`, because that
        /// is where the fact lives — see ``HikeLocalState/watchSessionID``.
        var recordedHikeID: @Sendable (_ sessionID: UUID, ModelContext) throws -> UUID?
        /// Whether a hike with this id is still in the store.
        var hikeExists: @Sendable (_ hikeID: UUID, ModelContext) throws -> Bool
        /// Whether the hiker deleted the hike this session became — see
        /// ``DeletedWatchWalk``.
        var wasDeleted: @Sendable (_ sessionID: UUID, ModelContext) throws -> Bool

        static let store = Self(
            recordedHikeID: { sessionID, context in
                var descriptor = FetchDescriptor<HikeLocalState>(
                    predicate: #Predicate { $0.watchSessionID == sessionID }
                )
                descriptor.fetchLimit = 1
                return try context.fetch(descriptor).first?.hikeID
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

    /// Inserts the hike's own `.recorded` walk beside it, in its context, so
    /// its History leads with the walk that drew it, as a recording saved on
    /// the phone does. Inserted rather than saved, so the hike and its walk
    /// land in one `save` or neither does.
    ///
    /// Measured from the saved line rather than from the watch's totals, for
    /// the reason in this file's header: its length is the hike's distance,
    /// and its active time is ``RouteTrim/recordedSeconds(of:)``, the figure
    /// a recording's own walk is measured by. A line of no length writes
    /// none, as on the phone.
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
