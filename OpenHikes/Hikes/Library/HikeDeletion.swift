//
//  HikeDeletion.swift
//  OpenHikes
//
//  Takes a whole hike out of the store, in the one order that survives being
//  interrupted. Every deletion of a saved hike goes through here.
//
//  A hike is a row, a `HikeLocalState` sidecar in the other store, photo files
//  that nothing else points at, and perhaps a workout in Health. They cannot
//  all go in one instant, so the deletion is *saved* first and the rest goes
//  only once it is on disk. A kill in between leaves files no `Hike` claims,
//  which ``OpenHikesModel/runLaunchSweeps(in:files:)`` sweeps in time. The
//  other way round would leave a hike in the list whose pixels no sweep can
//  bring back.
//
//  - **Health must never hold a walk this app does not.** The one record that
//    this device wrote a hike there, ``HikeLocalState/wroteToHealth``, goes
//    with the sidecar, so it is read before and spent after the save.
//  - **The watch offers a walk again until a receipt comes back**, and the
//    sidecar that would recognize it is gone. So a ``DeletedWatchWalk`` is
//    written in the *same* save as the deletion, and is taken back with it by a
//    refusal.
//

import Algorithms
import Foundation
import OpenHikesData
import OpenHikesShared
import os
import SwiftData

nonisolated enum HikeDeletion {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "HikeDeletion"
    )

    enum Outcome {
        /// On disk. The plan, when there is one, frees the tiles this hike had
        /// saved offline and no other hike claims. The caller spends it off the
        /// main thread.
        case committed(freeing: StoredTileDeletionPlan?)
        /// Refused, and everything put back, auto-save included.
        case refused
    }

    /// Deletes one hike out of the list, with auto-save, its tiles and what the
    /// widgets drew of it:
    ///
    /// - Auto-save stands down *first*. That folds its pending tiles into the
    ///   manifest, so none outlives the hike with nothing pointing at it.
    /// - The tile plan is built *second*, from that manifest and from the
    ///   sidecar, which goes with the hike. The caller spends it last.
    /// - A plan that cannot be built frees nothing: a claim set short by one
    ///   hike would cost that hike its saved map. The next launch trim reclaims
    ///   what is then unclaimed.
    ///
    /// - Parameter storageIsDurable: `false` on the in-memory fallback, whose
    ///   `hikes` lack every saved one. Any of those can claim the same tiles, so
    ///   none is freed. One of them can have this hike's id, where its recording
    ///   was recovered a second time, so the widgets' files stay for the next
    ///   launch's sweep of the pinned trails.
    /// - Parameter workouts: Where a hike's workout is removed from. `nil`, on
    ///   a launch with no Health writer, deletes none.
    @MainActor
    static func delete(
        _ hike: Hike,
        among hikes: [Hike],
        autoSave: AutoSaveController,
        storageIsDurable: Bool,
        store: HikePhotoStore = .shared,
        workouts: (any HikeWorkoutWriting)? = nil,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Outcome {
        let hikeID = hike.id
        let standDown = autoSave.standDown(for: hike)
        // The hike that is auto-saving may be another one, and `standDown`
        // covers only this one. Unfolded, its newest tiles would be missing
        // from the claims the plan is built from, and the plan would free them.
        autoSave.flushPendingKeys()
        let plan = storageIsDurable && hike.hasStoredTiles
            ? StoredTileDeletionPlan(removing: hike, among: hikes)
            : nil
        do {
            try delete([hike], store: store, workouts: workouts, save: save)
        } catch {
            if let standDown {
                autoSave.restoreAfterRefusal(standDown, for: hike)
            }
            return .refused
        }
        if storageIsDurable { clearWidgets(of: hikeID) }
        return .committed(freeing: plan)
    }

    /// A widget pinned to a hike keeps its copy of the trail through a
    /// deselection, so only the deletion can say otherwise. What was under way
    /// for the hike can file it again until
    /// ``BackgroundTrailTracker/letGo(ofDeletedHike:)``.
    static func clearWidgets(of hikeID: UUID) {
        SharedStore.clearTrailSnapshot(for: hikeID)
        SharedStore.clearBasemaps(for: hikeID)
    }

    /// Deletes these hikes, their sidecars and their photo files, in the order
    /// the file header gives, or throws and leaves every one as it was.
    ///
    /// A refused save is taken back by the context's rollback, because a
    /// deleted row cannot be put back by hand. So whatever the context already
    /// holds is committed first, in a save of its own: this is the shared main
    /// context, and a rename or a tile claim waiting there must not be lost to
    /// a refused deletion.
    ///
    /// - Parameter hikes: All from one store. A hike that was never inserted
    ///   needs no commit, and its files are free to go.
    /// - Parameter workouts: Where the hikes' workouts are removed from; `nil`
    ///   deletes none.
    /// - Parameter deletedAt: The date each hike's ``DeletedHikeLinks`` keeps.
    @MainActor
    static func delete(
        _ hikes: [Hike],
        store: HikePhotoStore = .shared,
        workouts: (any HikeWorkoutWriting)? = nil,
        deletedAt: Date = .now,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) throws {
        guard !hikes.isEmpty else { return }
        let files = hikes.flatMap { $0.photos.map(HikePhotoStore.PhotoFiles.init) }
        let context = hikes.firstNonNil(\.modelContext)
        do {
            // One that could not be read would stay behind, and with sync off
            // nothing sweeps it.
            for hike in hikes { _ = try hike.resolveLocalState() }
            if let context, context.hasChanges { try save(context) }
        } catch {
            logKept(error)
            throw error
        }
        // What the sidecars and the rows say is read while they are here to
        // ask. A write Health is still answering is named too, though it may
        // not have saved everything yet:
        // ``HikeWorkoutExport/write(_:with:filingInto:)`` finds its hike gone
        // when Health answers, and asks again.
        let healthHikeIDs = hikes.filter { $0.localState?.wroteToHealth == true }.map(\.id)
        let watchSessionIDs = hikes.compactMap { $0.localState?.watchSessionID }
        let deletedIDs = hikes.map(\.id)
        var rows: [ChildRows] = []
        for hike in hikes {
            // Before the row, because the sidecar is reached through the hike's
            // context, which a deleted row has none of. One left behind could
            // never be found again, and would claim this hike's tiles for good.
            hike.deleteLocalState()
            guard let hikeContext = hike.modelContext else { continue }
            rows.append(ChildRows(deleting: hike, in: hikeContext))
            // After the save above, which forgets what was read of a hike it
            // saved: a screen still showing the hike draws it once more after
            // the deletion.
            hike.resolveDecodedColumns()
            hikeContext.delete(hike)
        }
        if let context {
            for sessionID in watchSessionIDs {
                context.insert(DeletedWatchWalk(sessionID: sessionID))
            }
            // For every hike, whether or not it has a link here: the row of one
            // made on another device can still be on its way
            // (``HikeLinkSharing``).
            for hikeID in deletedIDs {
                context.insert(DeletedHikeLinks(hikeID: hikeID, deletedAt: deletedAt))
            }
            do {
                try save(context)
            } catch {
                context.rollback()
                for taken in rows { taken.restoreLists() }
                logKept(error)
                throw error
            }
        }
        HikePhotoImport.discardFiles(files, from: store)
        removeWorkouts(of: healthHikeIDs, from: workouts)
    }

    /// A hike's walks and places, deleted by hand ahead of the hike itself.
    ///
    /// On the iOS 18 floor, a rollback of a *cascaded* deletion crashes in
    /// SwiftData ("must be initialized with a known-keys dictionary", measured
    /// on 18.6). Rows deleted by hand, from lists emptied first, roll back
    /// without it. There the rollback restores the rows but not the hike's
    /// lists of them, which the next save would write empty, so a refusal puts
    /// the lists back by hand. On iOS 27 they are back already, and compare
    /// equal.
    @MainActor
    private struct ChildRows {
        let hike: Hike
        let walks: [HikeWalk]
        let points: [TrailPoint]

        init(deleting hike: Hike, in context: ModelContext) {
            self.hike = hike
            walks = hike.walks ?? []
            points = hike.trailPoints ?? []
            if !walks.isEmpty { hike.walks = [] }
            if !points.isEmpty { hike.trailPoints = [] }
            for walk in walks { context.delete(walk) }
            for point in points { context.delete(point) }
        }

        func restoreLists() {
            if (hike.walks ?? []).map(\.persistentModelID) != walks.map(\.persistentModelID) {
                hike.walks = walks
            }
            if (hike.trailPoints ?? []).map(\.persistentModelID) != points.map(\.persistentModelID) {
                hike.trailPoints = points
            }
        }
    }

    private static func logKept(_ error: any Error) {
        logger.error(
            """
            Kept a hike whose deletion could not be saved: \
            \(error.localizedDescription, privacy: .public)
            """
        )
    }

    /// Takes these hikes' workouts out of Health, once the save that deleted
    /// what marks them (``HikeLocalState/wroteToHealth``) has landed.
    /// Logged and never reported: the hike is gone either way, and a deletion
    /// must not fail because HealthKit would not answer.
    @MainActor
    static func removeWorkouts(
        of hikeIDs: [UUID],
        from workouts: (any HikeWorkoutWriting)?
    ) {
        guard let workouts, !hikeIDs.isEmpty else { return }
        Task {
            for hikeID in hikeIDs {
                do {
                    try await workouts.deleteWorkout(of: hikeID)
                } catch {
                    logger.error(
                        """
                        Health kept a workout whose hike was deleted: \
                        \(error.localizedDescription, privacy: .public)
                        """
                    )
                }
            }
        }
    }
}
