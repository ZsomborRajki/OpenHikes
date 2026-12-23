//
//  StoredTileDeletion.swift
//  OpenHikes
//
//  Taking one hike's offline map off the device. The tiles and the manifest
//  that claims them cannot go in one instant, so the emptied manifest is saved
//  first. A kill in between leaves tiles no hike claims, which the launch trim
//  reclaims. The other order leaves a hike claiming files that are gone: no
//  sweep corrects that, and the hiker finds out with no signal.
//

import Foundation
import OpenHikesData
import os
import SwiftData

nonisolated enum StoredTileDeletion {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "OfflineStorage"
    )

    /// Why a deletion did not happen. Every tile is still on the device.
    enum Failure: Equatable, Sendable {
        /// A claim could not be read, so nothing was written.
        case claimsUnreadable
        /// The store refused the commit, and the manifests and auto-save are
        /// back as they were.
        case notSaved
    }

    /// What the store did with the deletion, for the screen that asked.
    enum Outcome {
        /// Saved. The caller spends the plan off the main thread, once it has
        /// taken the coverage off screen.
        case committed(freeing: StoredTileDeletionPlan)
        /// Nothing was deleted, and nothing should leave the screen.
        case refused(Failure)
    }

    /// Forgets this hike's downloads and auto-saved tiles, commits that, and
    /// answers the plan that frees their files. The order is the rule:
    ///
    /// 1. Everything that can refuse is read before anything is written. A
    ///    surviving hike whose claim cannot be read refuses the deletion, or
    ///    its tiles would be taken for nobody's.
    /// 2. Auto-save stands down before the doomed claim is read, so the claim
    ///    holds what it saved since its last drain. It stays down until a hike
    ///    is selected anew or the switch is moved
    ///    (``AutoSaveController/holdDown(_:)``).
    /// 3. The emptied manifests are saved. A refusal puts them and auto-save
    ///    back, and deletes nothing.
    /// 4. Every download in flight is stood down, through the registry, since a
    ///    run outlives its screen. Another hike's too: its tiles are not
    ///    claimed yet, so this plan may free them.
    ///
    /// - Parameter downloads: Stood down only once the deletion is saved.
    /// - Parameter fetch: Every hike in the library. A failure refuses the
    ///   deletion.
    /// - Parameter save: The commit, which a suite can refuse.
    @MainActor
    static func delete(
        storedTilesOf hike: Hike,
        autoSave: AutoSaveController,
        downloads: OfflineDownloadRegistry = .shared,
        fetchingHikes fetch: () throws -> [Hike],
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Outcome {
        // Checked, because a write through a detached `Hike` does nothing and
        // reports nothing.
        guard hike.isAttached, let context = hike.modelContext else { return .refused(.notSaved) }

        // Before the survivors are read, because the hike being auto-saved is
        // usually another one: its newest tiles would be missing from its
        // claim, and this plan would free them. `holdDown` below covers only
        // this hike.
        autoSave.flushPendingKeys()

        let survivors: [TileOwnership]
        do {
            let hikes = try fetch()
            _ = try hike.resolveLocalState()
            survivors = try TileOwnership.claims(of: hikes.filter { $0.id != hike.id })
        } catch {
            logger.error(
                """
                Offline tiles were not deleted for hike \(hike.id, privacy: .public): \
                the device's tile claims could not be read.
                """
            )
            return .refused(.claimsUnreadable)
        }

        // Before the fold: what a refusal puts back, with the fold's keys added
        // on top by ``AutoSaveController``.
        let previousDownloads = hike.offlineDownloads
        let previousKeys = hike.autoSavedTileKeys
        let standDown = autoSave.holdDown(hike)
        let plan = StoredTileDeletionPlan(doomed: TileOwnership(hike), survivors: survivors)

        hike.offlineDownloads.removeAll()
        hike.autoSavedTileKeys.removeAll()
        do {
            try save(context)
        } catch {
            // Put back by hand. `rollback()` would also discard every other
            // pending edit in the shared context, and on iOS 18 it does not
            // undo an attribute written over an existing row.
            hike.offlineDownloads = previousDownloads
            hike.autoSavedTileKeys = previousKeys
            autoSave.releaseHold(on: hike, restoring: standDown)
            logger.error(
                """
                Offline tiles were not deleted for hike \(hike.id, privacy: .public): \
                \(error.localizedDescription, privacy: .public)
                """
            )
            return .refused(.notSaved)
        }

        downloads.standDown()
        return .committed(freeing: plan)
    }
}
