//
//  OfflineStorageActions.swift
//  OpenHikes
//
//  What Settings' storage page (``StorageSettings``) is allowed to measure and
//  delete, and what authorises it: a claim set from a fetch of the device's rows
//  that succeeded (``OpenHikesModel/savedLocalStates(in:)``).
//  `OpenHikesModel+LaunchSweeps.swift` says why a failed one must delete
//  nothing, and why each entry point is `static` and is handed its fetch.
//

import Foundation
import OpenHikesData

/// The three storage jobs behind the page's two tile amounts and its two
/// buttons.
///
/// The claims are snapshotted on the main actor, where reading SwiftData is
/// legal, and the disk work runs off it, as `TileCache` asserts.
///
/// Each answers a task, for the page to re-measure after and a test to await,
/// or `nil`, which is the refusal.
enum OfflineStorageActions {
    /// The bytes behind "Maps Saved with Hikes" and "Map Cache", split by the
    /// claim set, or `nil` if the claims could not be established, which
    /// leaves both of the page's buttons disabled.
    ///
    /// The inner task takes no explicit priority, so the first measurement
    /// keeps the one the view's `.task` gave it.
    static func measureDiskUsage(
        in cache: TileCache,
        fetchingLocalStates fetch: () throws -> [HikeLocalState]
    ) -> Task<TileCache.DiskUsage?, Never>? {
        guard let claims = try? OpenHikesModel.tileClaims(fetchingLocalStates: fetch) else { return nil }
        return Task { await diskUsage(claimedBy: claims, in: cache) }
    }

    /// "Clear Map Cache": frees every tile no hike claims.
    static func clearMapCache(
        in cache: TileCache,
        fetchingLocalStates fetch: () throws -> [HikeLocalState]
    ) -> Task<Void, Never>? {
        guard let claims = try? OpenHikesModel.tileClaims(fetchingLocalStates: fetch) else { return nil }
        return Task(priority: .utility) { await removeTiles(unclaimedBy: claims, from: cache) }
    }

    /// "Delete All Saved Tiles": empties every hike's manifest and then the
    /// cache itself, or touches neither. A fetch that failed would clear no
    /// manifest, and the hikes would go on listing tiles that are gone.
    ///
    /// The *Auto-Save Tiles* switch is left alone: reclaiming disk is not a
    /// decision about whether browsing should keep saving tiles.
    static func deleteAllTiles(
        in cache: TileCache,
        fetchingLocalStates fetch: () throws -> [HikeLocalState]
    ) -> Task<Void, Never>? {
        guard let states = try? fetch() else { return nil }
        for state in states where !state.autoSavedTileKeys.isEmpty {
            state.autoSavedTileKeys.removeAll()
        }
        return Task(priority: .utility) { await removeAllTiles(from: cache) }
    }

    @concurrent
    private static func diskUsage(
        claimedBy claims: [[String]],
        in cache: TileCache
    ) async -> TileCache.DiskUsage {
        cache.diskUsage(claimedBy: Set(claims.joined()))
    }

    @concurrent
    private static func removeTiles(unclaimedBy claims: [[String]], from cache: TileCache) async {
        cache.removeTiles(unclaimedBy: Set(claims.joined()))
    }

    @concurrent
    private static func removeAllTiles(from cache: TileCache) async {
        cache.removeAllTiles()
    }
}
