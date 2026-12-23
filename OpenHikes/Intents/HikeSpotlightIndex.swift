//
//  HikeSpotlightIndex.swift
//  OpenHikes
//
//  Puts saved hikes where a hiker searching their phone will find them.
//
//  A full replace at launch, with the library ``SharedHikeCatalogPublisher``
//  read. That type says why it is a sweep and not a write for each save.
//
//  Never from a test: `CSSearchableIndex` is the device's own index, and a
//  hosted run launches the app, so the sweep stays behind the test guard.
//

import AppIntents
import CoreSpotlight
import Foundation
import OpenHikesShared
import os

nonisolated enum HikeSpotlightIndex {
    private static let logger = Logger(subsystem: "OpenHikes", category: "Spotlight")

    /// Replaces the app's Spotlight entries with `reports`. A library that could
    /// not be read never reaches here, so a failed read empties nothing. Silent on
    /// failure, because nothing a hiker does waits on it.
    static func replaceEntries(with reports: [FinishedHikeReport]) async {
        let entities = reports.map(HikeEntity.init)
        let index = CSSearchableIndex.default()
        do {
            // Deleted before indexed: a hike deleted last session has no other way out.
            try await index.deleteAllSearchableItems()
            guard !entities.isEmpty else { return }
            try await index.indexAppEntities(entities)
        } catch {
            Self.logger.debug(
                "Spotlight indexing failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
