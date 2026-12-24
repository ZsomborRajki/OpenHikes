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
    /// Cancellable: a hike can hold thousands of files, and leaving the screen
    /// should stop the scan.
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

    /// Removes every cached tile (memory + ephemeral disk + durable disk).
    func removeAllTiles() {
        assertOffMainThread(
            "removeAllTiles() deletes every cached tile file synchronously — call it off the main thread"
        )
        mutationTokens.withLock { tokens in
            tokens.removeAll()
            memory.removeAllObjects()
            for file in allTileFiles(in: directory) + allTileFiles(in: durableDirectory) {
                _ = removeItemIgnoringNotFound(
                    at: file,
                    operation: "remove all tiles"
                )
            }
        }
    }

    /// Removes every tile `keys` doesn't claim. The memory tier goes whole:
    /// what is worth keeping is still on disk.
    func removeTiles(unclaimedBy keys: Set<String>) {
        assertOffMainThread(
            "removeTiles(unclaimedBy:) enumerates and deletes tile files synchronously — call it off the main thread"
        )
        let claimedNames = Set(keys.map(diskName(for:)))
        mutationTokens.withLock { tokens in
            tokens = tokens.filter { claimedNames.contains(diskName(for: $0.key)) }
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
    }

    /// Ceiling on tiles no hike claims, roughly 17,000 of them. A cap on the
    /// cache and never on offline coverage, which the hiker asked for: residue
    /// is the half that grows without anyone asking.
    static let cacheByteLimit: Int64 = 500 * 1024 * 1024

    /// How far under the limit a trim goes, so that it is an occasional job
    /// rather than one for a few tiles at every launch.
    private static let trimTargetFraction = 0.8

    /// Brings unclaimed tiles back under `limit`, and leaves everything `keys`
    /// claims alone. The oldest go first, by the date a tile was last fetched:
    /// the ground the hiker has been away from longest. No-op below the limit.
    /// Returns the bytes freed. `limit` is a parameter so tests can reach it.
    @discardableResult func trimCache(
        claimedBy keys: Set<String>,
        limit: Int64 = TileCache.cacheByteLimit
    ) -> Int64 {
        assertOffMainThread(
            "trimCache(claimedBy:) stats and deletes tile files synchronously — call it off the main thread"
        )
        let claimedNames = Set(keys.map(diskName(for:)))
        // One whose metadata cannot be read counts for nothing and goes first.
        let unclaimed = (allTileFiles(in: directory) + allTileFiles(in: durableDirectory))
            .filter { !claimedNames.contains($0.lastPathComponent) }
            .map { file -> (url: URL, size: Int64, modified: Date) in
                do {
                    let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    return (file, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
                } catch {
                    logFileError(error, operation: "read tile metadata", url: file)
                    return (file, 0, .distantPast)
                }
            }
        let total = unclaimed.reduce(Int64(0)) { $0 + $1.size }

        guard total > limit else { return 0 }

        // Disk only, as in `removeExpiredTiles()`: this runs at launch too, and
        // the memory tier holds the tiles on screen.
        let target = Int64(Double(limit) * Self.trimTargetFraction)
        var freed: Int64 = 0
        for file in unclaimed.sorted(by: { $0.modified < $1.modified }) {
            guard freed < total - target else { break }
            if removeItemIgnoringNotFound(at: file.url, operation: "trim cached tile") { freed += file.size }
        }
        #if DEBUG
        let freedStr = "Trimmed \(freed) bytes unclaimed (was \(total))"
        Self.logger.debug("\(freedStr, privacy: .public)")
        #endif
        return freed
    }

    /// Removes the saved tiles of a map the app no longer has: nothing draws
    /// them, and ``trimCache(claimedBy:limit:)`` leaves them for as long as a
    /// hike claims them. Runs at launch, beside
    /// ``OpenHikesModel/releaseClaimsOnRetiredMaps(fetchingLocalStates:save:)``.
    ///
    /// Durable tiles only. A browsing one goes by its age
    /// (``removeExpiredTiles(referenceDate:)``).
    func removeTilesOfRetiredMaps() {
        assertOffMainThread(
            "removeTilesOfRetiredMaps() enumerates and deletes tile files synchronously — call it off the main thread"
        )
        let prefixes = TileProvider.all.map { diskName(for: $0.id + "/") }
        for file in allTileFiles(in: durableDirectory) {
            let name = file.lastPathComponent
            // The zoom follows the id, or `osm` would answer for a tile of
            // `osm_raster` once that map is gone.
            let isDrawn = prefixes.contains { name.hasPrefix($0) && name.dropFirst($0.count).first?.isNumber == true }
            guard !isDrawn else { continue }
            _ = removeItemIgnoringNotFound(at: file, operation: "remove a retired map's tile")
        }
    }

    /// Removes the tiles for `keys` from every tier. Missing files are ignored.
    func removeTiles(forKeys keys: [String]) {
        assertOffMainThread(
            "removeTiles(forKeys:) deletes two files per key synchronously — call it off the main thread"
        )
        for key in keys {
            let paths = filePaths(forKey: key)
            mutationTokens.withLock { tokens in
                tokens = tokens.filter { $0.key != key }
                // swiftlint:disable:next legacy_objc_type
                memory.removeObject(forKey: key as NSString)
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
    }
}
