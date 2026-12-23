//
//  OfflineDownloadClaim.swift
//  OpenHikes
//
//  Recording which hike owns the tiles a download wrote, before anything
//  reports the map as saved.
//
//  The bytes land first, because there is nothing to claim until they are on
//  disk. Until the claim is saved they are tiles no hike claims, which
//  `TileCache.trimCache(claimedBy:limit:)` may delete at any launch: a map the
//  hiker paid for and would lose.
//
//  So the claim is made by the run's own task, never by a screen, which the run
//  outlives. And the phase the UI reads is published only once the store has
//  accepted it.
//

import Foundation
import OpenHikesData
import os
import SwiftData

nonisolated enum OfflineDownloadClaim {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "OfflineDownload"
    )

    /// Why coverage that reached disk could not be claimed.
    enum Failure: Equatable, Error, Sendable {
        /// The hike left the store while its tiles were fetched. Checked,
        /// because writing a manifest through a detached ``Hike`` does nothing
        /// and reports nothing.
        case hikeIsGone
        /// The store refused the commit, or could not read what the hike's
        /// sidecar already holds. The manifest is as it was either way.
        case notSaved
    }

    /// Merges `record` into the hike's manifest and commits it.
    ///
    /// A refusal puts the manifest back, or whichever autosave comes next would
    /// make true a claim the hiker was told they don't have. Only this change
    /// is undone: rolling the shared context back would discard every other
    /// pending edit.
    ///
    /// - Parameter save: The commit, which a suite can refuse.
    @MainActor
    static func commit(
        _ record: OfflineDownloadRecord,
        for hike: Hike,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) throws(Failure) {
        guard hike.isAttached, let context = hike.modelContext else { throw .hikeIsGone }
        // Read before anything is written, because the merge drops its write
        // without an error when the sidecar cannot be read
        // (``Hike/resolveLocalState()``).
        let previousState: HikeLocalState?
        do {
            previousState = try hike.resolveLocalState()
        } catch {
            logger.error(
                """
                Offline download coverage could not be committed for hike \
                \(hike.id, privacy: .public): its device-local record could not be read.
                """
            )
            throw .notSaved
        }
        let previousDownloads = previousState?.offlineDownloads ?? []
        hike.mergeOfflineDownload(record)
        do {
            try save(context)
        } catch {
            if let previousState {
                previousState.offlineDownloads = previousDownloads
            } else {
                hike.deleteLocalState()
            }
            logger.error(
                """
                Offline download coverage could not be committed for hike \
                \(hike.id, privacy: .public): \(error.localizedDescription, privacy: .public)
                """
            )
            throw .notSaved
        }
    }
}
