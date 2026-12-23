//
//  TileCache+StorageManagement.swift
//  OpenHikes
//

import Algorithms
import Foundation
import os
import Synchronization

nonisolated extension TileCache {

    // MARK: Storage management

    /// How the tiles on disk divide between offline coverage and browsing.
    struct DiskUsage: Equatable, Sendable {
        /// Bytes of the tiles some hike's manifest claims, which a cache clear
        /// keeps.
        var claimed: Int64 = 0
        /// Bytes of everything else. The TTL sweep,
        /// ``trimCache(claimedBy:limit:)`` and Settings' *Clear Map Cache*,
        /// ``removeTiles(unclaimedBy:)``, reclaim these.
        var unclaimed: Int64 = 0

        var total: Int64 { claimed + unclaimed }
    }

    /// Splits every tile on disk into the ones `keys` claims and the rest. Not
    /// by storage tier, which says how a tile was fetched and not whether a
    /// hike still wants it.
    func diskUsage(claimedBy keys: Set<String>) -> DiskUsage {
        assertOffMainThread(
            "diskUsage(claimedBy:) enumerates and stats every cached tile file — call it off the main thread"
        )
        let claimedNames = Set(keys.map(diskName(for:)))
        var usage = DiskUsage()
        // Durable first, then skip any name already seen, so a tile counts
        // once.
        let files = allTileFiles(in: durableDirectory) + allTileFiles(in: directory)
        for file in files.uniqued(on: \.lastPathComponent) {
            if claimedNames.contains(file.lastPathComponent) {
                usage.claimed += fileSize(file)
            } else {
                usage.unclaimed += fileSize(file)
            }
        }
        return usage
    }

    /// Bytes used by the tiles for `keys` that are on disk: the durable copy if
    /// there is one, otherwise the browsing one, and never both.
    ///
    /// Cancellable: a full offline download is thousands of files, and leaving
    /// the screen should stop the scan.
    func bytes(forKeys keys: [String]) throws(CancellationError) -> Int64 {
        assertOffMainThread(
            "bytes(forKeys:) stats up to two files per key — call it off the main thread"
        )
        var total: Int64 = 0
        for (index, key) in keys.enumerated() {
            if index.isMultiple(of: 32), Task.isCancelled { throw CancellationError() }
            let (cached, durable) = filePaths(forKey: key)
            let durableSize = fileSize(durable)
            total += durableSize > 0 ? durableSize : fileSize(cached)
        }
        return total
    }

    /// Which of `keys` have a file in the durable tier, which a resumed
    /// download asks before it skips a tile an earlier run claimed. The claim
    /// can outlive the file: the durable directory is not in the device backup,
    /// so a restored phone has the claims without the tiles. A browsed copy
    /// does not count.
    @concurrent
    func durableKeys(among keys: Set<String>) async throws(CancellationError) -> Set<String> {
        assertOffMainThread(
            "durableKeys(among:) stats one file per key — call it off the main thread"
        )
        var present: Set<String> = []
        for (index, key) in keys.enumerated() {
            if index.isMultiple(of: 32), Task.isCancelled { throw CancellationError() }
            if FileManager.default.fileExists(atPath: filePaths(forKey: key).durable.path) {
                present.insert(key)
            }
        }
        return present
    }

    /// Removes every cached tile (memory + ephemeral disk + durable disk).
    func removeAllTiles() {
        assertOffMainThread(
            "removeAllTiles() deletes every cached tile file synchronously — call it off the main thread"
        )
        mutationVersions.withLock { versions in
            // The epoch, because nothing is left for any token to be valid
            // against.
            versions.invalidateAll()
            memory.removeAllObjects()
            for file in allTileFiles(in: directory) + allTileFiles(in: durableDirectory) {
                _ = removeItemIgnoringNotFound(
                    at: file,
                    operation: "remove all tiles"
                )
            }
        }
        // Unmeasured rather than zero, which would assume every file really
        // went.
        invalidateDurableMeasurements()
    }

    /// Removes every tile `keys` doesn't claim. The memory tier goes whole:
    /// what is worth keeping is still on disk.
    func removeTiles(unclaimedBy keys: Set<String>) {
        assertOffMainThread(
            "removeTiles(unclaimedBy:) enumerates and deletes tile files synchronously — call it off the main thread"
        )
        let claimedNames = Set(keys.map(diskName(for:)))
        mutationVersions.withLock { versions in
            // One epoch bump for the whole sweep: nothing is being browsed
            // while Settings clears, and a row per file would lengthen a lock
            // hold that already spans two directory walks.
            versions.invalidateAll()
            memory.removeAllObjects()
            for file in allTileFiles(in: directory)
                + allTileFiles(in: durableDirectory)
            where !claimedNames.contains(file.lastPathComponent) {
                _ = removeItemIgnoringNotFound(
                    at: file,
                    operation: "remove unclaimed tile"
                )
            }
        }
        invalidateDurableMeasurements()
    }

    /// Ceiling on tiles no hike claims, roughly 17,000 of them. A cap on the
    /// cache and never on offline coverage, which the hiker asked for: residue
    /// is the half that grows without anyone asking.
    static let cacheByteLimit: Int64 = 500 * 1024 * 1024

    /// How far under the limit a trim goes, so that it is an occasional job
    /// rather than one for a few tiles at every launch.
    private static let trimTargetFraction = 0.8

    /// Brings unclaimed tiles back under `limit`, oldest first, and leaves
    /// everything `keys` claims alone. No-op below the limit. Returns the bytes
    /// freed. `limit` is a parameter so tests can reach it.
    @discardableResult func trimCache(
        claimedBy keys: Set<String>,
        limit: Int64 = TileCache.cacheByteLimit
    ) -> Int64 {
        assertOffMainThread(
            "trimCache(claimedBy:) stats and deletes tile files synchronously — call it off the main thread"
        )
        let claimedNames = Set(keys.map(diskName(for:)))
        let unclaimed = agedTileFiles(in: [directory, durableDirectory]) { name in
            !claimedNames.contains(name)
        }
        let total = unclaimed.reduce(Int64(0)) { $0 + $1.size }

        guard total > limit else { return 0 }

        // Disk only, as in `removeExpiredTiles()`: this runs at launch too, and
        // the memory tier holds the tiles on screen.
        let target = Int64(Double(limit) * Self.trimTargetFraction)
        let freed = removeOldestFirst(
            unclaimed,
            freeing: total - target,
            operation: "trim cached tile"
        )
        #if DEBUG
        let freedStr = "Trimmed \(freed) bytes unclaimed (was \(total))"
        Self.logger.debug("\(freedStr, privacy: .public)")
        #endif
        invalidateDurableMeasurements()
        return freed
    }

    /// Removes the tiles for `keys` from every tier. Missing files are ignored.
    func removeTiles(forKeys keys: [String]) {
        assertOffMainThread(
            "removeTiles(forKeys:) deletes two files per key synchronously — call it off the main thread"
        )
        for key in keys {
            let name = diskName(for: key)
            mutationVersions.withLock { versions in
                versions.invalidate(name)
                // swiftlint:disable:next legacy_objc_type
                memory.removeObject(forKey: key as NSString)
                let paths = filePaths(forKey: key)
                _ = removeItemIgnoringNotFound(
                    at: paths.cached,
                    operation: "remove cached tile"
                )
                _ = removeItemIgnoringNotFound(
                    at: paths.durable,
                    operation: "remove durable tile"
                )
            }
        }
        invalidateDurableMeasurements()
    }
}
