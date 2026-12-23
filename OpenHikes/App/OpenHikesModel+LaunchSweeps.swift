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
//  Each rule is `static` and is handed its fetch, because nothing makes a
//  `ModelContext` throw on demand. Without that seam a `guard` here could
//  become `?? []` with every test still passing.
//

import Foundation
import OpenHikesData
import os
import SwiftData

// MARK: - Logging

extension OpenHikesModel {
    nonisolated static let sweepLogger = Logger(subsystem: "OpenHikes", category: "LaunchSweeps")
}

// MARK: - Claims

/// What authorizes the two claim-based sweeps to delete anything. These throw
/// rather than return an empty set, so a caller can only spend claims it has.
extension OpenHikesModel {
    /// Every hike that is holding tiles, as the ownership records a trim is
    /// measured against. Two reads can fail here, the fetch and the
    /// device-local sidecar each claim is stored in, and
    /// ``TileOwnership/claims(of:)`` propagates both.
    static func tileClaims(
        fetchingHikes fetch: () throws -> [Hike]
    ) throws -> [TileOwnership] {
        try TileOwnership.claims(of: fetch())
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
}

// MARK: - Sweeps

extension OpenHikesModel {
    /// Takes the tiles of a map the app no longer has out of every hike's
    /// claims, whose files ``TileCache/removeTilesOfRetiredMaps()`` deletes.
    /// Left in, they would count against ``AutoSaveTileStore/tileCap`` for
    /// good. Before auto-save takes up a hike, whose keys it then holds.
    func releaseClaimsOnRetiredMaps(in modelContext: ModelContext) {
        Self.releaseClaimsOnRetiredMaps(
            fetchingLocalStates: { try modelContext.fetch(FetchDescriptor<HikeLocalState>()) },
            save: { try modelContext.save() }
        )
    }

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

    /// Evicts cached tiles no hike claims any more, down to the cache limit.
    func trimTileCache(in modelContext: ModelContext) {
        // Auto-save can have tiles on disk that no manifest claims yet.
        autoSaveController.flushPendingKeys()
        Self.trimTileCache(TileCache.shared) {
            try modelContext.fetch(FetchDescriptor<Hike>())
        }
    }

    /// `limit` is a parameter so that a test can reach the trim with a handful
    /// of tiles.
    static func trimTileCache(
        _ cache: TileCache,
        limit: Int64 = TileCache.cacheByteLimit,
        fetchingHikes fetch: () throws -> [Hike]
    ) {
        guard let claims = try? tileClaims(fetchingHikes: fetch) else { return }

        TileCache.scheduleMaintenance {
            cache.trimCache(claimedBy: claims.claimedKeys, limit: limit)
        }
    }

    /// Deletes photo files that no hike claims any more.
    func reclaimOrphanedPhotos(
        in modelContext: ModelContext,
        store: HikePhotoStore = .shared
    ) {
        Self.reclaimOrphanedPhotos(from: store) {
            try modelContext.fetch(FetchDescriptor<Hike>())
        }
    }

    /// Answers the sweep's task, or `nil` for a refusal. A test that proves
    /// the refusal deletes nothing has only that to wait on, because two
    /// unstructured tasks have no order between them.
    @discardableResult static func reclaimOrphanedPhotos(
        from store: HikePhotoStore,
        fetchingHikes fetch: () throws -> [Hike]
    ) -> Task<Void, Never>? {
        guard let claimed = try? photoClaims(fetchingHikes: fetch) else { return nil }
        return Task(priority: .utility) {
            await reclaim(claimed, in: store)
        }
    }

    @concurrent
    private static func reclaim(_ claimed: Set<String>, in store: HikePhotoStore) async {
        store.reclaimOrphans(claimedBy: claimed)
    }

    /// Deletes ``HikeLocalState`` rows whose hike is no longer in the store.
    ///
    /// The two stores cannot be related, so nothing cascades, and only a
    /// deletion made on this device reaches ``Hike/deleteLocalState()``. A
    /// hike deleted on another device leaves its row here, unreachable, with a
    /// `walkInProgress` that ``openWalkAtLaunch(now:fetchingLocalStates:)``
    /// would choose over every real one.
    func reclaimOrphanedLocalStates(in modelContext: ModelContext) {
        Self.reclaimOrphanedLocalStates(
            fetchingHikes: { try modelContext.fetch(FetchDescriptor<Hike>()) },
            fetchingLocalStates: { try modelContext.fetch(FetchDescriptor<HikeLocalState>()) },
            deleting: { orphans in
                for orphan in orphans { modelContext.delete(orphan) }
                try modelContext.save()
            }
        )
    }

    /// - Returns: the rows deleted: none for a refused fetch, no orphans, or a
    ///   commit the store would not take.
    @discardableResult static func reclaimOrphanedLocalStates(
        fetchingHikes fetchHikes: () throws -> [Hike],
        fetchingLocalStates fetchStates: () throws -> [HikeLocalState],
        deleting delete: ([HikeLocalState]) throws -> Void
    ) -> [HikeLocalState] {
        guard let hikes = try? fetchHikes(), let states = try? fetchStates() else { return [] }
        let live = Set(hikes.map(\.id))
        let orphans = states.filter { !live.contains($0.hikeID) }
        guard !orphans.isEmpty else { return [] }
        do {
            try delete(orphans)
        } catch {
            // Nothing is put back: an orphan is still an orphan, and the next
            // launch sweeps it again.
            sweepLogger.error(
                """
                Kept \(orphans.count) orphaned local state row(s) the store would not delete: \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return []
        }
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
    /// that a SwiftData predicate might not honour. Only one walk should be
    /// open. If two are, the newest is taken and the rest are left for the
    /// next sweep.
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

// MARK: - Device reports left behind

extension OpenHikesModel {
    /// Where a removed screen, Settings ▸ Device Reports, kept its MetricKit
    /// reports. Nothing writes here any more.
    nonisolated static let retiredDeviceReportsDirectory = URL.applicationSupportDirectory
        .appending(path: "FieldMetrics", directoryHint: .isDirectory)

    /// Deletes the reports an older install left behind, up to four megabytes.
    /// The folder was that screen's alone, so it goes whole, with no claim
    /// set.
    @concurrent
    static func removeRetiredDeviceReports(
        at directory: URL = retiredDeviceReportsDirectory
    ) async {
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else {
            return
        }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            sweepLogger.error(
                "Could not remove the retired device reports: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
