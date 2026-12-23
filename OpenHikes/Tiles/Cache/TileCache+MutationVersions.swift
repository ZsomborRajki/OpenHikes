//
//  TileCache+MutationVersions.swift
//  OpenHikes
//
//  Orders a tile's disk and memory writes against its deletion. A fetch takes a
//  token before it awaits the network and re-checks it before it files the
//  bytes, so a response that lands after the tile was deleted cannot put it
//  back.
//

import Foundation
import Synchronization

nonisolated extension TileCache {

    /// Above this many per-tile entries the table is compacted. Several fully
    /// saved hikes have to be deleted in one session to reach it.
    static let mutationKeyVersionLimit = 16_384

    struct MutationVersions {
        var global: UInt64 = 0

        /// Per-tile deletion counts, by **disk name**
        /// (``TileCache/diskName(for:)``), not cache key. The paths that delete
        /// enumerate files, and the flattening cannot be reversed. Nothing is
        /// lost by it: both tiers' URLs come from that name alone.
        var names: [String: UInt64] = [:]

        /// Injectable so a test reaches compaction in a handful of deletions.
        let keyLimit: Int

        init(keyLimit: Int = TileCache.mutationKeyVersionLimit) {
            self.keyLimit = keyLimit
        }

        /// Invalidates every token outstanding for one tile, by its disk name.
        ///
        /// Call inside the same lock acquisition as the deletion: that is what
        /// makes the two atomic against a fetch's "check, then write".
        mutating func invalidate(_ name: String) {
            names[name, default: 0] &+= 1
            compactIfNeeded()
        }

        /// Invalidates every token outstanding for every tile, for the paths
        /// that clear a whole directory: ``TileCache/removeAllTiles()`` and
        /// ``TileCache/removeTiles(unclaimedBy:)``.
        ///
        /// A loop that deletes one file at a time uses ``invalidate(_:)``, or
        /// each deletion would discard every correct response in flight. The
        /// per-tile entries go, because the epoch covers them.
        mutating func invalidateAll() {
            global &+= 1
            names.removeAll()
        }

        /// Bounds the table, which gains an entry per deleted tile. Clearing it
        /// alone would be a bug: a missing entry reads as 0, so an old token
        /// would compare equal again and write its tile. Raising the epoch
        /// invalidates them all instead, at the price of a response or two
        /// fetched again.
        private mutating func compactIfNeeded() {
            guard names.count > keyLimit else { return }
            invalidateAll()
        }
    }

    /// The token a fetch of `key` takes before it awaits the network, and
    /// re-checks before it files what came back.
    func mutationToken(forKey key: String) -> MutationToken {
        let name = diskName(for: key)
        return mutationVersions.withLock { versions in
            Self.mutationToken(forName: name, in: versions)
        }
    }

    /// The one place a tile's row in ``MutationVersions`` is located, so taking
    /// a token and re-checking one cannot drift apart. Call with
    /// ``mutationVersions`` held.
    static func mutationToken(
        forName name: String,
        in versions: MutationVersions
    ) -> MutationToken {
        MutationToken(global: versions.global, name: versions.names[name, default: 0])
    }
}
