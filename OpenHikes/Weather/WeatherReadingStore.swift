//
//  WeatherReadingStore.swift
//  OpenHikes
//
//  The last reading, carried across launches, so that a cold launch has a
//  badge before a location fix and a round trip.
//
//  A stored reading this build cannot read fails to decode and is fetched
//  again, never migrated (*Schema and migration policy*). So a field can be
//  added with no version and no decoding of the older shape.
//
//  One value in `UserDefaults` and not a row in either store: it is this
//  device's, it is small, and it is written a few times an hour.
//

import Foundation

/// A reading and the subject it was requested for, kept together so that a
/// focus that moves cannot move the forecast.
nonisolated struct StoredWeatherReading: Codable, Sendable {
    let snapshot: WeatherSnapshot
    let subject: WeatherSubject
}

final class WeatherReadingStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> StoredWeatherReading? {
        defaults.json(StoredWeatherReading.self, forKey: SettingsKey.lastWeatherReading)
    }

    func save(snapshot: WeatherSnapshot, subject: WeatherSubject) {
        defaults.setJSON(
            StoredWeatherReading(snapshot: snapshot, subject: subject),
            forKey: SettingsKey.lastWeatherReading
        )
    }
}
