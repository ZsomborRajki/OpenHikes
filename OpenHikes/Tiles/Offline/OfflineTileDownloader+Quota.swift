//
//  OfflineTileDownloader+Quota.swift
//  OpenHikes
//
//  What a download does about a provider whose terms cap how much may be kept
//  on the device (``TileProvider/durableQuota``). Its budget is clamped to the
//  ceiling. Its plan is measured against the space left before anything is
//  fetched. And its failure message says when the ceiling is what stopped it.
//

import Foundation

@MainActor
extension OfflineTileDownloader {
    /// The budget for one provider: ``tileBudget``, or fewer where the
    /// provider's durable ceiling could not hold that many. Stadia's holds
    /// roughly 3,400, so a full download would otherwise always end short.
    ///
    /// A pure function of the provider, because a completed download's keys are
    /// worked out again from it.
    nonisolated static func tileBudget(forProviderID providerID: String) -> Int {
        guard let limit = TileCache.durableByteLimit(forProviderID: providerID) else {
            return tileBudget
        }
        return min(tileBudget, Int(limit / TileCache.estimatedTileBytes))
    }
    /// What a capped provider's ceiling is short by, and what making room would
    /// cost.
    struct SpaceShortfall: Equatable, Sendable {
        /// Whose license sets the ceiling, not the style being saved.
        let licenseHolder: String
        /// Bytes to free from *other* saved maps for this download to fit.
        let bytesToFree: Int64
        /// The license's device-wide ceiling, for the message to quote.
        let limit: Int64
    }

    /// The durable-quota operations a download needs, injected so that a suite
    /// drives a ceiling of a few kilobytes against its own cache.
    struct QuotaBroker: Sendable {
        /// `nil` for a provider whose terms set no ceiling.
        var space: @Sendable (String) async -> (limit: Int64, used: Int64)?
        var reclaimable: @Sendable (String, Set<String>) async -> Int64
        var reclaim: @Sendable (String, Set<String>, Int64) async -> Int64
        /// Only bytes that would be added: a tile any hike already saved costs
        /// nothing.
        var additionalBytes: @Sendable (Set<String>) async -> Int64 = { keys in
            Int64(keys.count) * TileCache.estimatedTileBytes
        }

        static let live = Self(
            space: { providerID in
                await Self.offMain { TileCache.shared.durableSpace(forProviderID: providerID) }
            },
            reclaimable: { providerID, protected in
                await Self.offMain {
                    TileCache.shared.reclaimableDurableBytes(
                        forProviderID: providerID,
                        protecting: protected
                    )
                }
            },
            reclaim: { providerID, protected, bytes in
                await Self.offMain {
                    TileCache.shared.reclaimDurableBytes(
                        forProviderID: providerID,
                        protecting: protected,
                        byteCount: bytes
                    )
                }
            },
            additionalBytes: { keys in
                await Self.offMain {
                    TileCache.shared.estimatedAdditionalDurableBytes(forKeys: keys)
                }
            }
        )

        /// Every provider uncapped. What a test launch gets, because ``live``
        /// reads `TileCache.shared`, the host app's own store.
        static let unlimited = Self(
            space: { _ in nil },
            reclaimable: { _, _ in 0 },
            reclaim: { _, _, _ in 0 }
        )

        /// What ``OfflineTileDownloader`` takes when nothing is injected.
        static var standard: Self {
            AppLaunchEnvironment.isRunningTests ? .unlimited : .live
        }

        /// Each of these enumerates the durable tile directory.
        @concurrent
        private static func offMain<T: Sendable>(_ body: @Sendable () -> T) async -> T {
            body()
        }
    }

    /// What this download is short by, or `nil` when it fits, as it always does
    /// for a provider with no ceiling.
    ///
    /// An estimate, which only decides *whether to ask*: the reservation on the
    /// write path is what holds the limit. `tiles` is the whole plan, protected
    /// from reclaim, and `fetching` is what is left to fetch.
    func spaceShortfall(
        tiles: [Tile],
        fetching: [Tile],
        source: ActiveTileSource
    ) async -> SpaceShortfall? {
        guard let space = await quota.space(source.providerID),
              let license = TileCache.durableQuota(forProviderID: source.providerID)
        else { return nil }
        let fetchingKeys = Set(fetching.map { $0.cacheKey(providerID: source.providerID) })
        let required = await quota.additionalBytes(fetchingKeys)
        let available = max(0, space.limit - space.used)
        guard required > available else { return nil }

        // This download's own tiles are never candidates. Every other style the
        // license covers is, because the ceiling is shared.
        let plannedKeys = Set(tiles.map { $0.cacheKey(providerID: source.providerID) })
        let reclaimable = await quota.reclaimable(source.providerID, plannedKeys)
        let shortfall = min(required - available, reclaimable)
        guard shortfall > 0 else { return nil }

        return SpaceShortfall(
            licenseHolder: license.holder,
            bytesToFree: shortfall,
            limit: space.limit
        )
    }

    /// The shortfall a download is waiting on, when it is waiting.
    var pendingSpaceShortfall: SpaceShortfall? {
        guard case .needsSpace(let shortfall) = phase else { return nil }
        return shortfall
    }

    /// Why a partial download stopped. Worth another directory walk, because
    /// "try again" cannot work for a provider that has reached its ceiling.
    func failureMessage(
        savedCount: Int,
        plannedCount: Int,
        source: ActiveTileSource
    ) async -> String {
        if let space = await quota.space(source.providerID),
           space.used >= space.limit,
           let license = TileCache.durableQuota(forProviderID: source.providerID) {
            let name = license.holder
            let limit = ByteCountFormatter.string(fromByteCount: space.limit, countStyle: .file)
            return savedCount == 0
                ? String(localized: """
                    Saved maps from \(name) are full. Its license allows \(limit) of saved tiles on \
                    this device, across all its map styles — delete another saved map to make room.
                    """)
                : String(localized: """
                    Saved \(savedCount) of \(plannedCount) tiles, then reached the \(limit) \
                    \(name) allows on this device across all its map styles. Delete another \
                    saved map to make room.
                    """)
        }
        return savedCount == 0
            ? String(localized: "Couldn’t save any tiles. Check your connection and try again.")
            : String(localized: "Saved \(savedCount) of \(plannedCount) tiles. Try again to finish the download.")
    }

}
