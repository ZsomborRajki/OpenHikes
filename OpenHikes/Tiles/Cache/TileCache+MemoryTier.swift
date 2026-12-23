//
//  TileCache+MemoryTier.swift
//  OpenHikes
//
//  The tier the map draws from, and the only one a draw pass may touch. An
//  entry is either a current tile, held until its TTL runs out, or one admitted
//  as stale and held for a short recheck window
//  (``TileCache/MemoryTile/servedStaleAt``).
//

import Foundation
import os
import Synchronization

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

nonisolated extension TileCache {

    /// Bytes the decoded bitmap for `image` occupies: 256 KB for a raster tile,
    /// five to ten times its file, and four times that for one drawn from
    /// vector tiles. Measured rather than assumed, so a provider that serves a
    /// larger tile is charged for it.
    static func decodedByteCost(of image: TileImage) -> Int {
        #if canImport(UIKit)
        let bitmap = image.cgImage
        #elseif canImport(AppKit)
        let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        if let bitmap, bitmap.bytesPerRow > 0, bitmap.height > 0 { return bitmap.bytesPerRow * bitmap.height }
        // No bitmap to measure: estimated from the point size, because
        // `NSCache` treats a zero cost as free.
        return max(Int(image.size.width * image.size.height * 4), 1)
    }

    /// Puts a tile in the memory tier, charged at its decoded size. The one
    /// insertion point, because `setObject(_:forKey:)` without a cost enters as
    /// free and escapes the limit with no symptom.
    func cacheInMemory(
        _ image: TileImage,
        storedAt: Date,
        forKey key: String,
        servedStaleAt: Date? = nil
    ) {
        let tile = MemoryTile(image: image, storedAt: storedAt, servedStaleAt: servedStaleAt)
        // Priced first, so a larger tile raises the ceiling before the insert
        // would evict for it.
        memoryBudget.withLock { budget in
            if let limit = budget.noteAdmitted(cost: tile.byteCost) { memory.totalCostLimit = limit }
        }
        // swiftlint:disable:next legacy_objc_type
        memory.setObject(tile, forKey: key as NSString, cost: tile.byteCost)
    }

    /// The most the memory tier may hold however much the map draws: an eighth
    /// of the device's memory, which is 384 MB on a 3 GB phone and 2 GB on a 16
    /// GB Mac, and never less than ``memoryByteLimit``.
    static var memoryCeiling: Int {
        max(memoryByteLimit, Int(clamping: ProcessInfo.processInfo.physicalMemory / 8))
    }

    /// Records the tiles one of the map's draw calls painted, or missed, by the
    /// key each is held under, and fits the tier's ceiling to them.
    ///
    /// Called from MapKit's drawing threads. The limit is set under the lock,
    /// so two threads cannot leave the older answer standing.
    func noteDrawn(_ keys: [String], at now: ContinuousClock.Instant = .now) {
        guard !keys.isEmpty else { return }
        memoryBudget.withLock { budget in
            if let limit = budget.noteDrawn(keys, at: now) { memory.totalCostLimit = limit }
        }
    }

    /// Lets the memory tier down to ``memoryByteLimit`` when the map takes its
    /// tile overlay off. Apple's map draws no tiles, so nothing else would.
    func forgetDrawnTiles() {
        memoryBudget.withLock { budget in
            memory.totalCostLimit = budget.forgetDrawnTiles()
        }
    }

    /// How long stale coverage answers from the memory tier before the next
    /// draw reads the disk and asks for fresh bytes again. Short, because it
    /// shows ground that may have changed; long enough that a map held still is
    /// not reading the disk every draw pass.
    static let staleCoverageRecheckInterval: TimeInterval = 5 * 60

    /// Fast, synchronous, memory-only lookup, safe in the render loop.
    ///
    /// Applies the TTL as it reads, and the disk sweeps leave this tier alone,
    /// so this is the only thing keeping an expired tile off the screen. An
    /// entry admitted as stale answers for ``staleCoverageRecheckInterval``
    /// instead, or until ``staleCoverageInvalidatedAt`` moves past it. One
    /// ``isRedrawn(_:storedAt:)`` turns away is evicted as an expired one is.
    func memoryImage(forKey key: String, referenceDate: Date = Date()) -> TileImage? {
        // swiftlint:disable:next legacy_objc_type
        let cacheKey = key as NSString
        guard let tile = memory.object(forKey: cacheKey) else { return nil }
        let isUsable = if let servedStaleAt = tile.servedStaleAt {
            servedStaleAt > staleCoverageInvalidatedAt.withLock({ $0 })
                && referenceDate.timeIntervalSince(servedStaleAt) < Self.staleCoverageRecheckInterval
        } else {
            !isExpired(tile.storedAt, referenceDate: referenceDate)
                && !isRedrawn(key, storedAt: tile.storedAt)
        }
        guard isUsable else {
            memory.removeObject(forKey: cacheKey)
            return nil
        }
        return tile.image
    }

    /// Admits a stale or provisional tile to the memory tier, marked as such
    /// (``MemoryTile/servedStaleAt``). It goes to no disk.
    ///
    /// - Parameter readAt: When what the tile was drawn from was read, so that
    ///   a ``staleCoverageInvalidatedAt`` that came while it was drawn turns it
    ///   away.
    func publishStaleCoverage(
        _ image: TileImage,
        forKey key: String,
        token: MutationToken,
        readAt: Date = Date()
    ) -> Bool {
        let name = diskName(for: key)
        return mutationVersions.withLock { versions in
            guard token == Self.mutationToken(forName: name, in: versions) else { return false }
            cacheInMemory(image, storedAt: Date(), forKey: key, servedStaleAt: readAt)
            return true
        }
    }

    func publishDiskTile(
        _ tile: (image: TileImage, storedAt: Date),
        forKey key: String,
        token: MutationToken
    ) -> Bool {
        let name = diskName(for: key)
        return mutationVersions.withLock { versions in
            guard token == Self.mutationToken(forName: name, in: versions) else { return false }
            cacheInMemory(
                tile.image,
                storedAt: tile.storedAt,
                forKey: key
            )
            return true
        }
    }
}
