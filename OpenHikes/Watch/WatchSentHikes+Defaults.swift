//
//  WatchSentHikes+Defaults.swift
//  OpenHikes
//
//  Where the phone keeps its list of hikes sent to the watch, and how a hike
//  becomes a row on it.
//
//  In `UserDefaults` under ``SettingsKey/watchSentHikes``, beside the
//  switches the library also carries, and read the same way: every library
//  the watch is sent reads the list as it stands then — see
//  ``WatchSessionCoordinator/digest(of:defaults:)``. A list that cannot be
//  read is an empty one, as ``TrailStopRecents`` reads its own: what is lost
//  is which hikes the watch keeps, which the hiker sends again, and never a
//  hike.
//

import Foundation
import OpenHikesData
import OpenHikesShared
import os

/// `nonisolated` on the extension, as the repository instructions spell it:
/// the list is read wherever the library is built, which is not only the
/// main actor.
nonisolated extension WatchSentHikes {
    private static let logger = Logger(subsystem: "OpenHikes", category: "WatchLink")

    /// The list as `defaults` keeps it, or an empty one.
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

    /// Writes the list to `defaults`. A write that fails leaves the list in
    /// memory right for this launch, and the next starts from what was last
    /// written.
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
    /// `hike` as the watch lists it, by the rule every row of the library is
    /// read by, so a hike sent from its screen and the same hike read by the
    /// next sweep are one row.
    init(watchRowOf hike: Hike) {
        self = HikeEntity.summary(of: HikeIntentCoordinator.report(for: hike))
    }
}
