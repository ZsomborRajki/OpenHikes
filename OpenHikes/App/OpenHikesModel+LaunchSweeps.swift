//
//  OpenHikesModel+LaunchSweeps.swift
//  OpenHikes
//
//  The sweeps that run once at launch, and what authorizes them to delete
//  anything. Photo and tile deletion is fire-and-forget, so termination can
//  leave a file on disk with nothing pointing at it.
//
//  **A claim set from a failed fetch would delete everything**, because
//  `TileCache.trimCache(claimedBy:)` and
//  `HikePhotoStore.reclaimOrphans(claimedBy:)` cannot tell it from an honestly
//  empty one. So a fetch that fails sweeps nothing.
//
//  **A fetch that succeeds and finds no hike proves no deletion either.**
//  Signing out of iCloud takes the hikes off the device, and signing in again
//  brings them back a while into a launch. So a photo file goes only after an
//  ``UnclaimedWait``, a `HikeLocalState` row after one that counts from import
//  to import, and a tile is claimed by the row, whether or not its hike is here.
//
//  Each rule is `static` and is handed its fetch, because nothing makes a
//  `ModelContext` throw on demand. Without that seam a `guard` here could
//  become `?? []` with every test still passing.
//

import Foundation
import OpenHikesData
import os
import SwiftData
import UIKit

// MARK: - Logging

extension OpenHikesModel {
    nonisolated static let sweepLogger = Logger(subsystem: "OpenHikes", category: "LaunchSweeps")
}

// MARK: - Claims

/// What authorizes the two claim-based sweeps to delete anything. These throw
/// rather than return an empty set, so a caller can only spend claims it has.
extension OpenHikesModel {
    /// The tiles each hike claims, one that is missing included: a key whose
    /// tile is gone would still count against ``AutoSaveTileStore/tileCap``
    /// when the hike is back.
    static func tileClaims(
        fetchingLocalStates fetch: () throws -> [HikeLocalState]
    ) rethrows -> [[String]] {
        try fetch().map(\.autoSavedTileKeys)
    }

    /// Every file name any hike's photos occupy, thumbnails included: one left
    /// unclaimed is deleted and silently re-rendered.
    static func photoClaims(
        fetchingHikes fetch: () throws -> [Hike]
    ) rethrows -> Set<String> {
        var claimed = Set<String>()
        for photo in try fetch().flatMap(\.photos) {
            claimed.insert(photo.fileName)
            claimed.insert(photo.thumbnailFileName)
        }
        return claimed
    }

    /// Every saved hike, for a screen that deletes by what they claim. Throws
    /// on the in-memory fallback, whose own fetch succeeds and finds none.
    func savedHikes(in modelContext: ModelContext) throws -> [Hike] {
        guard storageIsDurable else { throw SavedHikesUnavailable() }
        return try modelContext.fetch(FetchDescriptor<Hike>())
    }

    /// The same for what this device keeps of each hike, those of a hike that
    /// is missing included.
    func savedLocalStates(in modelContext: ModelContext) throws -> [HikeLocalState] {
        guard storageIsDurable else { throw SavedHikesUnavailable() }
        return try modelContext.fetch(FetchDescriptor<HikeLocalState>())
    }
}

/// The saved hikes could not be opened, so nobody knows what they claim.
nonisolated struct SavedHikesUnavailable: Error {}

// MARK: - The launch's run

/// The files the launch sweeps delete from.
struct LaunchSweepFiles {
    let tiles: TileCache
    let photos: HikePhotoStore
    /// How long the rows of missing hikes have waited to be swept.
    let localStates: UnclaimedWait
    /// Lower in a test, which reaches the trim with a handful of tiles.
    var tileLimit = TileCache.cacheByteLimit

    /// `nil` under test, a hosted suite as well as UI automation, because its
    /// app opens the developer's own store, tiles and photos.
    static func forThisLaunch() -> Self? {
        guard !AppLaunchEnvironment.isRunningTests else { return nil }
        let waits = URL.applicationSupportDirectory.appending(path: "UnclaimedLocalStates.json")
        return Self(tiles: .shared, photos: .shared, localStates: UnclaimedWait(file: waits))
    }
}

extension OpenHikesModel {
    /// Runs every sweep, once a launch however often the map appears. Never on
    /// the in-memory fallback, whose fetches succeed and find no hike: every
    /// saved tile and photo file would look unclaimed.
    ///
    /// Before the map selects a hike, because auto-save then holds that hike's
    /// keys, and the claims on retired maps have to be out of them.
    ///
    /// - Parameter isUnlocked: Whether Health can be reached, asked at each
    ///   import.
    /// - Returns: The photo sweep's task, or `nil` where there is none: the
    ///   run was refused, or the hikes could not be read.
    @discardableResult func runLaunchSweeps(
        in modelContext: ModelContext,
        files: LaunchSweepFiles? = .forThisLaunch(),
        isUnlocked: @escaping () -> Bool = { UIApplication.shared.isProtectedDataAvailable }
    ) -> Task<Void, Never>? {
        guard let files, storageIsDurable, !hasRunLaunchSweeps else { return nil }
        hasRunLaunchSweeps = true
        // Auto-save can have tiles on disk that no manifest claims yet.
        autoSaveController.flushPendingKeys()
        // One read of each for all the sweeps, and one that failed refuses
        // every sweep that spends it.
        let states = Result { try modelContext.fetch(FetchDescriptor<HikeLocalState>()) }
        Self.releaseClaimsOnRetiredMaps(fetchingLocalStates: states.get) { try modelContext.save() }
        let hikes = Result { try modelContext.fetch(FetchDescriptor<Hike>()) }
        let photoSweep = Self.reclaimOrphanedPhotos(from: files.photos, fetchingHikes: hikes.get)
        Self.trimTileCache(files.tiles, limit: files.tileLimit, fetchingLocalStates: states.get)
        let workouts = hikeRecorder.workoutWriter
        cloudSync.importDidFinish = {
            // An import can come in the background, and a locked phone keeps
            // Health shut: the row would go and leave its workout behind.
            guard isUnlocked() else { return }
            Self.reclaimOrphanedLocalStates(in: modelContext, waiting: files.localStates, workouts: workouts)
        }
        if let hikeLinks {
            Task { await hikeLinks.sweep(in: modelContext) }
        }
        return photoSweep
    }
}

// MARK: - Sweeps

extension OpenHikesModel {
    /// Takes the tiles of a map the app no longer has out of every hike's
    /// claims, whose files ``TileCache/removeTilesOfRetiredMaps()`` deletes.
    /// Left in, they would count against ``AutoSaveTileStore/tileCap`` for
    /// good.
    ///
    /// A refused save puts the keys back by hand, as `StoredTileDeletion`
    /// does, and the next launch asks again.
    static func releaseClaimsOnRetiredMaps(
        fetchingLocalStates fetch: () throws -> [HikeLocalState],
        save: () throws -> Void
    ) {
        guard let states = try? fetch() else { return }
        let prefixes = TileProvider.all.map { $0.id + "/" }
        let isRetired = { (key: String) in !prefixes.contains { key.hasPrefix($0) } }
        var previous: [(state: HikeLocalState, keys: [String])] = []
        for state in states {
            let keys = state.autoSavedTileKeys
            guard keys.contains(where: isRetired) else { continue }
            previous.append((state, keys))
            state.autoSavedTileKeys.removeAll(where: isRetired)
        }
        guard !previous.isEmpty else { return }
        do {
            try save()
        } catch {
            for (state, keys) in previous { state.autoSavedTileKeys = keys }
            sweepLogger.error(
                "Kept the claims on retired maps' tiles: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    /// Evicts cached tiles no hike claims any more, down to `limit`.
    static func trimTileCache(
        _ cache: TileCache,
        limit: Int64,
        fetchingLocalStates fetch: () throws -> [HikeLocalState]
    ) {
        guard let claims = try? tileClaims(fetchingLocalStates: fetch) else { return }

        TileCache.scheduleMaintenance {
            cache.trimCache(claimedBy: Set(claims.joined()), limit: limit)
        }
    }

    /// Deletes photo files that no hike has claimed for long enough.
    ///
    /// Answers the sweep's task, or `nil` for a refusal. A test that proves
    /// the refusal deletes nothing has only that to wait on, because two
    /// unstructured tasks have no order between them.
    static func reclaimOrphanedPhotos(
        from store: HikePhotoStore,
        now: Date = .now,
        fetchingHikes fetch: () throws -> [Hike]
    ) -> Task<Void, Never>? {
        guard let claimed = try? photoClaims(fetchingHikes: fetch) else { return nil }
        return Task(priority: .utility) {
            await reclaim(claimed, in: store, now: now)
        }
    }

    @concurrent
    private static func reclaim(_ claimed: Set<String>, in store: HikePhotoStore, now: Date) async {
        store.reclaimOrphans(claimedBy: claimed, now: now)
    }

    /// Deletes ``HikeLocalState`` rows whose hike is no longer in the store.
    ///
    /// The two stores cannot be related, so nothing cascades, and only a
    /// deletion made on this device reaches ``Hike/deleteLocalState()``. A
    /// hike deleted on another device leaves its row here, unreachable, and its
    /// tiles claimed. That deletion comes with an import, so the sweep runs at
    /// each, and never while signed out. One import need not bring back every
    /// hike that signing out took, which is what `wait` is for.
    ///
    /// The row is the one record that this device wrote the hike to Health,
    /// where no other device can delete it, so the workout goes with it.
    ///
    /// - Parameter workouts: Where the workouts are removed from, or `nil` on a
    ///   launch with no Health.
    /// - Returns: the rows deleted: none for a refused fetch, a library with no
    ///   hike in it, no orphan that has waited long enough, or a commit the
    ///   store would not take.
    @discardableResult static func reclaimOrphanedLocalStates(
        in context: ModelContext,
        waiting wait: UnclaimedWait,
        workouts: (any HikeWorkoutWriting)? = nil,
        fetchingHikes hikes: (ModelContext) throws -> [Hike] = { try $0.fetch(FetchDescriptor()) },
        fetchingLocalStates states: (ModelContext) throws -> [HikeLocalState] = { try $0.fetch(FetchDescriptor()) },
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> [HikeLocalState] {
        // The rows first: a hike can be saved or imported between the two, and
        // its row must not look orphaned.
        guard let found = try? states(context),
              let live = try? Set(hikes(context).map(\.id)), !live.isEmpty else { return [] }
        let missing = found.filter { !live.contains($0.hikeID) }
        let due = wait.over(for: Set(missing.map(\.hikeID.uuidString)), at: .now)
        let orphans = missing.filter { due.contains($0.hikeID.uuidString) }
        // What the shared context already holds is committed first, so that a
        // refusal rolls back the deletions alone.
        guard !orphans.isEmpty, !context.hasChanges || (try? save(context)) != nil else { return [] }
        let healthHikeIDs = orphans.filter(\.wroteToHealth).map(\.hikeID)
        for orphan in orphans { context.delete(orphan) }
        do {
            try save(context)
        } catch {
            // Left in the context, they would go with its next save, by when a
            // hike may be back.
            context.rollback()
            sweepLogger.error(
                """
                Kept \(orphans.count) orphaned local state row(s) the store would not delete: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return []
        }
        HikeDeletion.removeWorkouts(of: healthHikeIDs, from: workouts)
        return orphans
    }
}

// MARK: - The walk left open

extension OpenHikesModel {
    /// What a launch found in the sidecar about a walk under way.
    enum OpenWalkAtLaunch: Equatable {
        /// Nothing was open.
        case absent
        /// The sidecar could not be read. Closes nothing: a walk that cannot
        /// be seen is not a walk that is over.
        case unreadable
        /// A walk recent enough to still be the hiker's, to adopt.
        case resume(HikeLocalState, TrailWalkRecord)
        /// A walk older than ``TrailWalkPolicy/staleAtLaunchAfter``, to close
        /// as abandoned. It is kept if it covered enough, with no lingering
        /// panel.
        case abandon(HikeLocalState, TrailWalkRecord)
    }

    /// The whole sidecar is scanned, because the column is a `Codable` value
    /// that a SwiftData predicate might not honour. Two can be open, one from
    /// before its hike went missing: the newest is taken, and the rest are left
    /// for the next launch or for a start on their hike.
    static func openWalkAtLaunch(
        now: Date,
        fetchingLocalStates fetch: () throws -> [HikeLocalState]
    ) -> OpenWalkAtLaunch {
        guard let states = try? fetch() else { return .unreadable }
        let open = states
            .compactMap { state in state.walkInProgress.map { (state, $0) } }
            .max { $0.1.startedAt < $1.1.startedAt }
        guard let (state, record) = open else { return .absent }
        return record.isStale(at: now) ? .abandon(state, record) : .resume(state, record)
    }
}
