//
//  HikeDetailView+OfflineStorage.swift
//  OpenHikes
//
//  A hike's saved tiles, measured and deleted.
//

import OpenHikesData
import SwiftUI

nonisolated enum OfflineStorageMeasurement {
    /// `@concurrent` keeps this in the caller's task, whose cancellation then
    /// stops the scan.
    @concurrent
    static func measure(
        autoSavedTileKeys: [String],
        cache: TileCache
    ) async throws(CancellationError) -> Int64 {
        assertOffMainThread(
            "Offline-storage measurement must stay off the main thread"
        )
        guard !Task.isCancelled else { throw CancellationError() }
        return try cache.bytes(forKeys: Array(Set(autoSavedTileKeys)))
    }
}

extension HikeDetailView {
    /// Forgets this hike's tiles, and deletes them from disk once the store
    /// has accepted it. The order, and what a refusal puts back, are
    /// ``StoredTileDeletion``'s.
    func deleteStoredTiles() {
        switch StoredTileDeletion.delete(
            storedTilesOf: hike,
            autoSave: autoSave,
            fetchingHikes: { try savedHikes(modelContext) }
        ) {
        case let .committed(deletionPlan):
            Task(priority: .utility) {
                await deletionPlan.removeExclusiveTiles(from: .shared)
            }
        case let .refused(failure):
            storageDeletionFailure = failure
        }
    }
}
