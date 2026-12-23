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

/// `nonisolated` on the extension: the list is read wherever the library is
/// built, which is not only the main actor.
nonisolated extension WatchSentHikes {
    static func stored(in defaults: UserDefaults) -> Self {
        defaults.json(Self.self, forKey: SettingsKey.watchSentHikes) ?? Self()
    }

    /// Writes the list to `defaults`.
    func store(in defaults: UserDefaults) {
        defaults.setJSON(self, forKey: SettingsKey.watchSentHikes)
    }
}

extension SharedHikeSummary {
    /// `hike` as the watch lists it, by the rule the library's sweep reads
    /// every row by, so that the two are one row.
    init(watchRowOf hike: Hike) {
        self = HikeEntity.summary(of: HikeIntentCoordinator.report(for: hike))
    }
}
