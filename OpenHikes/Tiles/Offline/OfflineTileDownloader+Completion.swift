//
//  OfflineTileDownloader+Completion.swift
//  OpenHikes
//
//  What a finished run amounts to: the record of its coverage, which a hike
//  then claims, and what is said when no hike could.
//

import Foundation
import OpenHikesData

extension OfflineTileDownloader {
    /// The coverage a run ended with, or `nil` when it saved nothing.
    ///
    /// A complete record lists no keys, because
    /// ``storedTileKeys(route:offlineDownloads:)`` works them out from its box.
    /// A partial one lists the keys it verified on disk.
    ///
    /// - Parameter plannedCount: How many tiles the run set out to save.
    /// - Parameter footprint: The box the run was planned over; see
    ///   ``OfflineDownloadRecord/footprint``.
    nonisolated static func coverage(
        savedKeys: [String],
        plannedCount: Int,
        source: ActiveTileSource,
        footprint: OfflineDownloadFootprint?
    ) -> OfflineDownloadRecord? {
        if savedKeys.count == plannedCount {
            return OfflineDownloadRecord(
                providerID: source.providerID,
                maxZoom: source.maximumZ,
                footprint: footprint
            )
        }
        guard !savedKeys.isEmpty else { return nil }
        return OfflineDownloadRecord(
            providerID: source.providerID,
            maxZoom: source.maximumZ,
            savedTileKeys: savedKeys,
            footprint: footprint
        )
    }

    /// Said when the tiles landed but no hike could claim them. No count of
    /// what was saved: the hiker has a download to run again, not a map to
    /// finish.
    static let unclaimedMessage =
        String(localized: "Downloaded the map, but couldn’t record it for this hike. Try again.")
}
