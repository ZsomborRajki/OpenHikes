//
//  TileCache+DurableQuota.swift
//  OpenHikes
//
//  Enforces the ceiling on durably stored tiles that
//  ``TileProvider/durableQuota`` declares, a promise to the tile host whose
//  terms are quoted at ``DurableTileQuota/stadia``. It is the device's and the
//  license's: every style sharing a quota is counted, refused, reclaimed and
//  trimmed together, so no per-hike or per-style cap could keep it.
//
//  The policy splits by intent. Auto-save *refuses*: at the ceiling a browsed
//  tile stays in the browsing tier. A download the hiker asked for may
//  *reclaim* other saved tiles, because the ceiling is roughly one route's
//  worth, and only after a confirmation that names the cost.
//  ``enforceDurableByteLimits()`` corrects a store that is already over.
//

import Foundation
import os
import Synchronization

nonisolated extension TileCache {

    /// How far under a ceiling ``enforceDurableByteLimits()`` trims, so that
    /// the ceiling does not bind again within a few tiles.
    private static var durableTrimTargetFraction: Double { 4.0 / 5.0 }

    /// The provider that owns `key`, which ``TileCacheKey`` spells
    /// `providerID/z/x/y`.
    static func providerID(forKey key: String) -> String? {
        guard let slash = key.firstIndex(of: "/") else { return nil }
        return String(key[key.startIndex..<slash])
    }

    /// The provider that owns a durable tile file, whose name is
    /// ``diskName(for:)``'s.
    ///
    /// Longest id first, because an id may contain the `_` that separates it:
    /// `osm` would otherwise claim every tile of `osm_dark`.
    static func providerID(forDiskName name: String) -> String? {
        candidateProviderIDs.first { name.hasPrefix($0 + "_") }
    }

    /// A file named for no provider counts against no ceiling.
    private static let candidateProviderIDs: [String] = {
        TileProvider.all.map(\.id).sorted { $0.count > $1.count }
    }()

    /// The quota `providerID`'s durable tiles count against, or `nil` where its
    /// terms set none.
    static func durableQuota(forProviderID providerID: String?) -> DurableTileQuota? {
        guard let providerID else { return nil }
        return TileProvider.all.first { $0.id == providerID }?.durableQuota
    }

    /// Whether the durable tile file `name` counts against `quota`, in any
    /// style it covers.
    static func diskName(_ name: String, countsAgainst quota: DurableTileQuota) -> Bool {
        durableQuota(forProviderID: providerID(forDiskName: name)) == quota
    }

    /// The providers whose durable tiles a reclaim for `providerID` may take:
    /// every style its quota covers, or only its own where it has none.
    static func providerIDs(sharingCeilingWith providerID: String) -> Set<String> {
        guard let quota = durableQuota(forProviderID: providerID) else { return [providerID] }
        return Set(quota.providers.map(\.id))
    }

    /// The license's own ceiling for `providerID`, or `nil` where its terms set
    /// none. An instance uses ``durableByteLimit(for:)``, which applies the
    /// test scale.
    static func durableByteLimit(forProviderID providerID: String?) -> Int64? {
        durableQuota(forProviderID: providerID)?.byteLimit
    }

    /// This cache's effective ceiling for `quota`.
    func durableByteLimit(for quota: DurableTileQuota) -> Int64 {
        guard durableByteLimitScale != 1 else { return quota.byteLimit }
        return max(1, Int64(Double(quota.byteLimit) * durableByteLimitScale))
    }

    // MARK: Measurement

    /// Ensures `quota`'s durable total is known, walking the directory once if
    /// not.
    ///
    /// **Call with no other lock held**, because of that walk. Two threads
    /// racing here both measure, which is wasteful but not wrong.
    func ensureDurableMeasurement(for quota: DurableTileQuota) {
        assertOffMainThread(
            "ensureDurableMeasurement enumerates the durable tile directory — call it off the main thread"
        )
        let measured = durableQuotaBytes.withLock { $0[quota.id] != nil }
        guard !measured else { return }

        var total: Int64 = 0
        for file in allTileFiles(in: durableDirectory)
        where Self.diskName(file.lastPathComponent, countsAgainst: quota) {
            total += fileSize(file)
        }
        durableQuotaBytes.withLock { bytes in
            // Another thread's measurement may have had writes recorded against
            // it since, so it is at least as current as this one.
            guard bytes[quota.id] == nil else { return }
            bytes[quota.id] = total
        }
    }

    /// Forgets every measured total, so the next reservation measures again.
    /// For a deletion path that does not know exactly what it freed: one missed
    /// decrement would leave the total too high for good, and refusing writes.
    ///
    /// ``reclaimDurableBytes(forProviderID:protecting:byteCount:)`` and
    /// ``trimDurableTiles(for:limit:)`` sum what they removed, so they apply a
    /// relative delta instead, which keeps a reservation made while they
    /// walked. A refresh adjusts too, or a download over stale coverage would
    /// walk the directory once a tile.
    func invalidateDurableMeasurements() {
        durableQuotaBytes.withLock { $0.removeAll() }
    }

    /// Moves the *measured* total of `providerID`'s quota by `delta`, and does
    /// nothing when there is none: `delta` installed as a total would leave out
    /// everything already on disk, and the next measurement reads what this
    /// caller wrote anyway.
    ///
    /// Safe with ``mutationVersions`` held: it takes the inner lock and never
    /// walks.
    func adjustDurableBytes(forProviderID providerID: String?, by delta: Int64) {
        guard delta != 0,
              let quota = Self.durableQuota(forProviderID: providerID)
        else { return }

        durableQuotaBytes.withLock { bytes in
            guard let current = bytes[quota.id] else { return }
            bytes[quota.id] = max(0, current + delta)
        }
    }

    /// A rough per-tile size, for deciding up front whether a download can fit.
    /// Nothing is enforced with it: ``reserveDurableBytes(forKey:byteCount:)``
    /// weighs each tile as it arrives.
    static var estimatedTileBytes: Int64 { 30 * 1024 }

    /// How much of `providerID`'s ceiling is spent, in every style sharing it,
    /// or `nil` where its terms set none.
    func durableSpace(forProviderID providerID: String) -> (limit: Int64, used: Int64)? {
        guard let quota = Self.durableQuota(forProviderID: providerID) else { return nil }
        ensureDurableMeasurement(for: quota)
        let used = durableQuotaBytes.withLock { $0[quota.id] ?? 0 }
        return (durableByteLimit(for: quota), used)
    }

    /// Estimates only new durable storage: a tile already saved, whatever its
    /// age, is already charged to the quota.
    func estimatedAdditionalDurableBytes(forKeys keys: Set<String>) -> Int64 {
        assertOffMainThread(
            "estimatedAdditionalDurableBytes stats durable tile files — call it off the main thread"
        )
        return keys.reduce(into: Int64(0)) { bytes, key in
            let durable = filePaths(forKey: key).durable
            if storedModificationDate(for: durable, in: .durable) == nil {
                bytes += Self.estimatedTileBytes
            }
        }
    }

    /// Bytes a reclaim for `providerID` could free: every style's durable tiles
    /// under its quota, less the keys `protecting` names.
    func reclaimableDurableBytes(
        forProviderID providerID: String,
        protecting protectedKeys: Set<String>
    ) -> Int64 {
        assertOffMainThread(
            "reclaimableDurableBytes enumerates the durable tile directory — call it off the main thread"
        )
        return reclaimCandidates(forProviderID: providerID, protecting: protectedKeys)
            .reduce(Int64(0)) { $0 + $1.size }
    }

    /// Frees at least `byteCount` of the durable tiles under `providerID`'s
    /// quota, oldest first, never touching a key `protecting` names. Returns
    /// the bytes freed, short only when nothing was left to take. Across the
    /// quota, because it is the shared ceiling that is short.
    ///
    /// The one path that deletes coverage a hike still claims because the hiker
    /// said so, behind ``OfflineTileDownloader/Phase/needsSpace(_:)``'s
    /// confirmation, and never for auto-save. The hike keeps its manifest
    /// entry, and the tile refills when that ground is browsed online.
    @discardableResult func reclaimDurableBytes(
        forProviderID providerID: String,
        protecting protectedKeys: Set<String>,
        byteCount: Int64
    ) -> Int64 {
        assertOffMainThread(
            "reclaimDurableBytes stats and deletes tile files synchronously — call it off the main thread"
        )
        guard byteCount > 0 else { return 0 }
        let freed = removeOldestFirst(
            reclaimCandidates(forProviderID: providerID, protecting: protectedKeys),
            freeing: byteCount,
            operation: "reclaim durable tile for a confirmed download"
        )
        adjustDurableBytes(forProviderID: providerID, by: -freed)
        return freed
    }

    // MARK: Reservation

    /// Claims `byteCount` of the ceiling `key`'s provider counts against, or
    /// reports that there is no room. `true` at once for a provider with none.
    ///
    /// A `true` *is* the accounting, so a write that lands does nothing
    /// further. One that does not end with `byteCount` newly on disk, because
    /// the write failed or another writer's copy was already there, must be
    /// given back with ``releaseDurableBytes(forKey:byteCount:)``.
    func reserveDurableBytes(forKey key: String, byteCount: Int64) -> Bool {
        guard let quota = Self.durableQuota(forProviderID: Self.providerID(forKey: key)) else {
            return true
        }
        let limit = durableByteLimit(for: quota)

        ensureDurableMeasurement(for: quota)

        return durableQuotaBytes.withLock { bytes in
            let current = bytes[quota.id] ?? 0
            guard current + byteCount <= limit else { return false }
            bytes[quota.id] = current + byteCount
            return true
        }
    }

    /// Gives back a reservation that put no new bytes on disk.
    func releaseDurableBytes(forKey key: String, byteCount: Int64) {
        adjustDurableBytes(forProviderID: Self.providerID(forKey: key), by: -byteCount)
    }

    /// Whether the ceiling `key`'s provider counts against is reached. Explains
    /// a refusal or saves a request; ``reserveDurableBytes(forKey:byteCount:)``
    /// is the decision, and is atomic.
    func isDurableLimitReached(forKey key: String) -> Bool {
        guard let quota = Self.durableQuota(forProviderID: Self.providerID(forKey: key)) else {
            return false
        }
        let limit = durableByteLimit(for: quota)
        ensureDurableMeasurement(for: quota)
        return durableQuotaBytes.withLock { ($0[quota.id] ?? 0) >= limit }
    }

    // MARK: Enforcement

    /// Brings any quota over its ceiling back under it, oldest tile first and
    /// whichever style it belongs to. Returns the bytes freed.
    ///
    /// Runs at launch and normally frees nothing. It corrects a store filled
    /// before the ceiling existed, or before a provider lowered it. It does
    /// delete tiles a hike claims, because the terms leave no other way back
    /// under.
    @discardableResult func enforceDurableByteLimits() -> Int64 {
        assertOffMainThread(
            "enforceDurableByteLimits() stats and deletes tile files synchronously — call it off the main thread"
        )
        // Each quota once: trimming per provider would give each style the
        // whole ceiling.
        var freed: Int64 = 0
        for quota in DurableTileQuota.all {
            freed += trimDurableTiles(for: quota, limit: durableByteLimit(for: quota))
        }
        return freed
    }

    /// Deletes the oldest durable tiles under `quota` until its total is under
    /// `limit` with headroom. No-op when it already is.
    private func trimDurableTiles(for quota: DurableTileQuota, limit: Int64) -> Int64 {
        let tiles = agedTileFiles(in: [durableDirectory]) { name in
            Self.diskName(name, countsAgainst: quota)
        }
        let total = tiles.reduce(Int64(0)) { $0 + $1.size }

        guard total > limit else {
            // This walk is the lazy measurement's, so install its answer,
            // unless one arrived meanwhile and already counts bytes this walk
            // could not have seen.
            durableQuotaBytes.withLock { bytes in
                guard bytes[quota.id] == nil else { return }
                bytes[quota.id] = total
            }
            return 0
        }

        let target = Int64(Double(limit) * Self.durableTrimTargetFraction)
        let freed = removeOldestFirst(
            tiles,
            freeing: total - target,
            operation: "trim durable tile over license limit"
        )

        // A relative delta: a tile reserved since the walk is in the current
        // total but not in `total`. Without a live measurement, the walked
        // figure stands in.
        durableQuotaBytes.withLock { bytes in
            if let current = bytes[quota.id] {
                bytes[quota.id] = max(0, current - freed)
            } else {
                bytes[quota.id] = max(0, total - freed)
            }
        }
        Self.logger.notice(
            // swiftlint:disable:next line_length
            "Trimmed \(freed, privacy: .public) durable bytes for \(quota.id, privacy: .public) (was \(total, privacy: .public), limit \(limit, privacy: .public))"
        )
        return freed
    }
}
