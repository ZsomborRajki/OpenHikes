//
//  HikeDetailView+OfflineStorage.swift
//  OpenHikes
//
//  A hike's saved tiles, measured and deleted.
//

import OpenHikesData
import SwiftData
import SwiftUI

nonisolated enum OfflineStorageMeasurement {
    /// `@concurrent` keeps this in the caller's task, so
    /// ``HikeDetailView/invalidateStoredBytesMeasurement()`` cancels the scan.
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
    // MARK: Offline storage

    /// Measures this hike's saved tiles, off the main actor
    /// (``OfflineStorageMeasurement``). Auto-saved tiles come through
    /// ``scheduleStoredBytesRefresh()``, so a run of them is one measurement.
    func refreshStoredBytes() {
        invalidateStoredBytesMeasurement()
        let autoSavedTileKeys = hike.autoSavedTileKeys
        guard !autoSavedTileKeys.isEmpty else {
            storedBytes = 0
            return
        }
        storedBytesMeasurementTask = Task(priority: .utility) {
            let bytes: Int64
            do throws(CancellationError) {
                bytes = try await OfflineStorageMeasurement.measure(
                    autoSavedTileKeys: autoSavedTileKeys,
                    cache: .shared
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            storedBytes = bytes
        }
    }

    /// A fresh reader for each task: a stream cancelled by a push stays ended,
    /// while the screen's state survives for Back.
    func storedBytesRefreshEvents() -> AsyncStream<Int> {
        storedBytesRefreshes.events(bufferingPolicy: .bufferingNewest(1))
    }

    func scheduleStoredBytesRefresh() {
        guard !hike.autoSavedTileKeys.isEmpty else {
            invalidateStoredBytesMeasurement()
            storedBytes = 0
            return
        }
        storedBytesRefreshes.send(storedBytesMeasurementGeneration)
    }

    func invalidateStoredBytesMeasurement() {
        storedBytesMeasurementTask?.cancel()
        storedBytesMeasurementTask = nil
        storedBytesMeasurementGeneration &+= 1
    }

    /// Forgets this hike's tiles, and deletes them from disk once the store
    /// has accepted it. The order, and what a refusal puts back, are
    /// ``StoredTileDeletion``'s.
    func deleteStoredTiles() {
        switch StoredTileDeletion.delete(
            storedTilesOf: hike,
            autoSave: autoSave,
            fetchingHikes: { try modelContext.fetch(FetchDescriptor<Hike>()) }
        ) {
        case let .committed(deletionPlan):
            // Only once the coverage is gone: after a refusal the row still
            // describes the map the hike has.
            invalidateStoredBytesMeasurement()
            storedBytes = 0
            Task(priority: .utility) {
                await deletionPlan.removeExclusiveTiles(from: .shared)
            }
        case let .refused(failure):
            storageDeletionFailure = failure
        }
    }
}
