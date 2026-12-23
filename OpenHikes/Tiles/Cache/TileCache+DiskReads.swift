//
//  TileCache+DiskReads.swift
//  OpenHikes
//
//  Which of the two disk tiers answers a load, and on what terms. A browsing
//  tile is offered only while it is current. A durable one, saved for a trip,
//  is offered stale when that is all there is: the phone that cannot refresh a
//  tile is the one that most needs it.
//

import Algorithms
import Foundation
import os

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

nonisolated extension TileCache {

    /// What this device holds for a key, before any request is considered.
    struct StoredTileLookup {
        /// A tile from memory, or a current one from disk. `.failed` if a
        /// deletion raced the read, and `nil` when neither has it.
        var answer: TileLoadResult?
        /// Whether a durable copy exists, current or not: the tier a refetched
        /// tile is written back to.
        var wasDurable = false
        /// Whether that copy is past its age.
        var hasStaleCoverage = false
    }

    /// Memory, then disk, publishing a disk hit to memory. Every load comes
    /// through here, so the map's read outside the gate cannot disagree with
    /// the one under it.
    func lookUpStoredTile(forKey key: String, token: MutationToken) -> StoredTileLookup {
        if let cached = memoryImage(forKey: key) { return StoredTileLookup(answer: .loaded(cached)) }
        return lookUpDiskTile(forKey: key, token: token)
    }

    /// The disk half of ``lookUpStoredTile(forKey:token:)``, which the map's
    /// refresh asks on its own.
    func lookUpDiskTile(forKey key: String, token: MutationToken) -> StoredTileLookup {
        // Read before the disk lookup, which deletes an expired browsing file
        // as it finds it. A copy ``isRedrawn(_:storedAt:)`` turns away counts
        // as past its age.
        let durableStoredAt = storedModificationDate(for: filePaths(forKey: key).durable, in: .durable)
        var lookup = StoredTileLookup(
            wasDurable: durableStoredAt != nil,
            hasStaleCoverage: durableStoredAt.map { isExpired($0) || isRedrawn(key, storedAt: $0) }
                ?? false
        )

        // A stale durable tile with a browsing duplicate is reconciled first:
        // the lookup below unlinks an expired browsing file, which may be the
        // newer of the two.
        if lookup.hasStaleCoverage { reconcileStaleDuplicate(forKey: key) }

        if let tile = freshDiskImage(forKey: key) {
            lookup.answer = publishDiskTile(tile, forKey: key, token: token) ? .loaded(tile.image) : .failed
        }
        return lookup
    }

    /// The tile on disk *and still current*, ephemeral tier first. A durable
    /// tile past its TTL is left out so that the load can try to refresh it;
    /// ``durableImage(forKey:)`` is the fallback.
    func freshDiskImage(forKey key: String) -> (image: TileImage, storedAt: Date)? {
        let name = diskName(for: key)
        return [StorageTier.browsing, .durable].firstNonNil { tier in
            let file = directory(for: tier).appendingPathComponent(name)
            guard let storedAt = storedModificationDate(for: file, in: tier),
                  !isExpired(storedAt),
                  !isRedrawn(key, storedAt: storedAt),
                  let image = decodedTile(at: file)
            else { return nil }
            return (image, storedAt)
        }
    }

    /// The durable tile for `key` whatever its age, for a load about to draw it
    /// stale.
    func durableImage(forKey key: String) -> TileImage? {
        decodedTile(at: filePaths(forKey: key).durable)
    }

    /// The stale durable tile for `key`, published to the memory tier marked as
    /// stale, without which it would never be drawn
    /// (``MemoryTile/servedStaleAt``). `nil` if the bytes cannot be read or a
    /// deletion took them, and the caller reports its original outcome.
    func staleCoverage(
        forKey key: String,
        reason: String,
        token: MutationToken
    ) -> TileImage? {
        guard let image = durableImage(forKey: key) else { return nil }
        guard publishStaleCoverage(image, forKey: key, token: token) else { return nil }
        #if DEBUG
        Self.logger.debug(
            "Served saved tile \(key, privacy: .public) past its TTL: \(reason, privacy: .public)"
        )
        #endif
        return image
    }

    /// What a load that will not open a connection returns: saved coverage
    /// where there is any, and `otherwise` where there is not. `reason` names
    /// the refusal, from the network policy or a `Retry-After`, in the log.
    func withheldFetch(
        forKey key: String,
        reason: String,
        hasStaleCoverage: Bool,
        token: MutationToken,
        otherwise: TileLoadResult
    ) -> TileLoadResult {
        guard hasStaleCoverage,
              let stale = staleCoverage(forKey: key, reason: reason, token: token)
        else { return otherwise }
        return .loaded(stale)
    }

    /// The same ground in the map's other colors, for a tile the device has no
    /// copy of and may not ask for: the hiker saved or browsed the light map,
    /// and the map turned dark with the phone (``MapChoice``) out of signal.
    ///
    /// Published as stale coverage is, so in memory alone, and the tile itself
    /// is asked for as soon as a request is allowed. `nil` where a stale copy
    /// of its own exists, which is the better tile.
    func otherAppearance(
        ofKey key: String,
        after stored: StoredTileLookup,
        token: MutationToken
    ) -> TileLoadResult? {
        guard !stored.hasStaleCoverage,
              let tile = TileCacheKey.named(key),
              let other = TileProvider.otherAppearance(ofProviderID: tile.providerID)
        else { return nil }
        let otherKey = TileCacheKey.namespaced(providerID: other.id, z: tile.z, x: tile.x, y: tile.y)
        guard let image = freshDiskImage(forKey: otherKey)?.image ?? durableImage(forKey: otherKey),
              publishStaleCoverage(image, forKey: key, token: token)
        else { return nil }
        return .loaded(image)
    }

    private func decodedTile(at file: URL) -> TileImage? {
        do {
            let data = try Data(contentsOf: file)
            guard let image = TileImage(data: data) else {
                Self.logger.error(
                    "Cached tile could not be decoded at \(file.path, privacy: .public)"
                )
                return nil
            }
            return image
        } catch {
            logFileError(
                error,
                operation: "read cached tile",
                url: file
            )
            return nil
        }
    }
}
