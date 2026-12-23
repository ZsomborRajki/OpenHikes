//
//  HikeDetailView+OfflineStorage.swift
//  OpenHikes
//
//  A hike's saved tiles, measured and deleted.
//

import CoreLocation
import OpenHikesData
import SwiftData
import SwiftUI

nonisolated enum OfflineStorageMeasurement {
    /// `@concurrent` keeps this in the caller's task, so
    /// ``HikeDetailView/invalidateStoredBytesMeasurement()`` cancels the loops
    /// below.
    @concurrent
    static func measure(
        route: [RouteCoordinate],
        offlineDownloads: [OfflineDownloadRecord],
        autoSavedTileKeys: [String],
        cache: TileCache
    ) async throws(CancellationError) -> Int64 {
        assertOffMainThread(
            "Offline-storage measurement must stay off the main thread"
        )
        let downloadedKeys = try OfflineTileDownloader.storedTileKeys(
            route: route.clCoordinates(),
            offlineDownloads: offlineDownloads
        )
        guard !Task.isCancelled else { throw CancellationError() }
        let keys = Array(Set(downloadedKeys).union(autoSavedTileKeys))
        return try cache.bytes(forKeys: keys)
    }
}

extension HikeDetailView {
    // MARK: Offline storage

    /// Measures this hike's saved tiles. Read only array references here: the
    /// tile grids, the union of keys and the disk are
    /// ``OfflineStorageMeasurement``'s, off the main actor. Auto-saved tiles
    /// come through ``scheduleStoredBytesRefresh()``, so a run of them is one
    /// measurement.
    ///
    /// Along the screen's ``ShownLine``, never `hike.route`. A download
    /// recorded without its box is recomputed along the line, so before that
    /// lands there is nothing to measure it by, and the preparation that reads
    /// it measures then.
    func refreshStoredBytes() {
        guard let route = line.current?.route ?? (hike.offlineDownloads.isEmpty ? [] : nil) else {
            invalidateStoredBytesMeasurement()
            return
        }
        refreshStoredBytes(along: route)
    }

    /// The same, along `route`, the line the preparation has just read.
    func refreshStoredBytes(along route: [RouteCoordinate]) {
        invalidateStoredBytesMeasurement()
        let offlineDownloads = hike.offlineDownloads
        let autoSavedTileKeys = hike.autoSavedTileKeys
        guard !offlineDownloads.isEmpty || !autoSavedTileKeys.isEmpty else {
            storedBytes = 0
            return
        }
        storedBytesMeasurementTask = Task(priority: .utility) {
            let bytes: Int64
            do throws(CancellationError) {
                bytes = try await OfflineStorageMeasurement.measure(
                    route: route,
                    offlineDownloads: offlineDownloads,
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

    /// Where a download's verified coverage is recorded, bound to *this* hike
    /// as the download starts. Leaving the screen cancels nothing, and one
    /// `HikeDetailView` can outlive the hike it was drawn for, so a hike read
    /// when the last tile lands could be the wrong one.
    var offlineDownloadClaim: OfflineTileDownloader.Claim {
        let target = hike
        return { record in try OfflineDownloadClaim.commit(record, for: target) }
    }

    /// A fresh reader for each task: a stream cancelled by a push stays ended,
    /// while the screen's state survives for Back.
    func storedBytesRefreshEvents() -> AsyncStream<Int> {
        storedBytesRefreshes.events(bufferingPolicy: .bufferingNewest(1))
    }

    func scheduleStoredBytesRefresh() {
        guard !hike.offlineDownloads.isEmpty || !hike.autoSavedTileKeys.isEmpty else {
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
            // describes the map the hike has. The deletion has stopped the
            // runs in flight. This clears the result this screen's own last
            // run still shows.
            downloader.cancel()
            invalidateStoredBytesMeasurement()
            storedBytes = 0
            // Working out the keys is real CPU work, so it is inside the
            // plan's `@concurrent` removal.
            Task(priority: .utility) {
                await deletionPlan.removeExclusiveTiles(from: .shared)
            }
        case let .refused(failure):
            storageDeletionFailure = failure
        }
    }

}
