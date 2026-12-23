//
//  WatchSentHikes+Defaults.swift
//  OpenHikes
//
//  Where the phone keeps its list of hikes sent to the watch, and how a hike
//  becomes a row on it. A list that cannot be read is an empty one: what is
//  lost is which hikes the watch keeps, and never a hike.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os

/// `nonisolated` on the extension: the list is read wherever the library is
/// built, which is not only the main actor.
nonisolated extension WatchSentHikes {
    private static let logger = Logger(subsystem: "OpenHikes", category: "WatchLink")

    static func stored(in defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: SettingsKey.watchSentHikes) else { return Self() }
        do {
            return try JSONDecoder().decode(Self.self, from: data)
        } catch {
            logger.error(
                "The hikes sent to the watch could not be read: \(error.localizedDescription, privacy: .public)"
            )
            return Self()
        }
    }

    /// Writes the list to `defaults`.
    func store(in defaults: UserDefaults) {
        do {
            defaults.set(try JSONEncoder().encode(self), forKey: SettingsKey.watchSentHikes)
        } catch {
            Self.logger.error(
                "The hikes sent to the watch could not be stored: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}

extension SharedHikeSummary {
    /// `hike` as the watch lists it, by the rule the library's sweep reads
    /// every row by, so that the two are one row.
    init(watchRowOf hike: Hike) {
        self = HikeEntity.summary(of: HikeIntentCoordinator.report(for: hike))
    }
}
