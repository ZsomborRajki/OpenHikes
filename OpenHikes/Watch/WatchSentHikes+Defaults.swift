//
//  WatchSentHikes+Defaults.swift
//  OpenHikes
//
//  Where the phone keeps its list of hikes sent to the watch. A list that
//  cannot be read is an empty one: what is lost is which hikes the watch keeps,
//  and never a hike.
//

import Foundation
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
