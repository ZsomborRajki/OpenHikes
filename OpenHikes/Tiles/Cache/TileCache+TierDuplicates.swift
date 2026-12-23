//
//  TileCache+TierDuplicates.swift
//  OpenHikes
//
//  One file per key, and which of the two tiers holds it
//  (``TileCache/filePaths(forKey:)``). The write paths keep that rule with what
//  is here, and it heals a duplicate an older build left.
//
//  Durable wins, because the bytes are the same and a hike counts on the copy
//  the OS may not reclaim. Unless the browsing copy is the newer: a durable
//  tile is not deleted for its age, so it may be week-old ground beside the
//  only fresh tile on the device. Then the newer bytes are kept, in the durable
//  tier.
//

import Foundation
import os
import Synchronization

nonisolated extension TileCache {

    /// Replaces durable coverage with a *newer* browsing copy of the same key.
    ///
    /// Returns whether it did. `false`, also when either date cannot be read,
    /// leaves both files as they were, for the caller to resolve. Call with
    /// ``mutationVersions`` held.
    func adoptNewerCachedCopy(cached: URL, durable: URL, diskName name: String) -> Bool {
        guard let cachedAt = modificationDate(of: cached),
              let durableAt = modificationDate(of: durable),
              cachedAt > durableAt
        else { return false }

        let previousBytes = fileSize(durable)
        let adoptedBytes = fileSize(cached)
        do {
            // Written over the destination rather than moved onto it: the saved
            // copy must never be absent, not even for a rename that fails once
            // it has been cleared.
            try Data(contentsOf: cached).write(to: durable, options: .atomic)
        } catch {
            logFileError(error, operation: "adopt newer cached tile", url: cached)
            return false
        }
        // The write stamps the file with now, and the TTL reads the date as
        // when the bytes were fetched. A failure only delays the refresh.
        try? FileManager.default.setAttributes(
            [.modificationDate: cachedAt],
            ofItemAtPath: durable.path
        )
        _ = removeItemIgnoringNotFound(
            at: cached,
            operation: "remove adopted cached tile"
        )
        adjustDurableBytes(
            forProviderID: Self.providerID(forDiskName: name),
            by: adoptedBytes - previousBytes
        )
        return true
    }

    /// Resolves a duplicate for `key` whose durable side has gone stale,
    /// keeping the newer bytes.
    ///
    /// The load path asks this before ``TileCache/freshDiskImage(forKey:)``,
    /// which unlinks a browsing file past the TTL as it reads: with both copies
    /// stale, that would delete the newer one. The key is durable already, so
    /// no claim and no reservation changes hands.
    func reconcileStaleDuplicate(forKey key: String) {
        let paths = filePaths(forKey: key)
        guard FileManager.default.fileExists(atPath: paths.cached.path) else { return }
        let name = diskName(for: key)
        mutationVersions.withLock { _ in
            guard !adoptNewerCachedCopy(cached: paths.cached, durable: paths.durable, diskName: name) else {
                return
            }
            discardRedundantCachedCopy(forKey: key)
        }
    }

    /// Drops a browsing copy of a tile that is stored durably too. Called after
    /// every write, since the map's and a download's are ordered only by
    /// chance.
    ///
    /// A caller resolving a duplicate it did not write asks
    /// ``adoptNewerCachedCopy(cached:durable:diskName:)`` first.
    func discardRedundantCachedCopy(forKey key: String) {
        let (cached, durable) = filePaths(forKey: key)
        guard FileManager.default.fileExists(atPath: durable.path) else { return }
        _ = removeItemIgnoringNotFound(
            at: cached,
            operation: "remove redundant cached tile"
        )
    }

}
