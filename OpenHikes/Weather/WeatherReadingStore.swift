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
        guard let data = defaults.data(forKey: SettingsKey.lastWeatherReading) else { return nil }
        return try? JSONDecoder().decode(StoredWeatherReading.self, from: data)
    }

    func save(snapshot: WeatherSnapshot, subject: WeatherSubject) {
        let reading = StoredWeatherReading(snapshot: snapshot, subject: subject)
        guard let data = try? JSONEncoder().encode(reading) else { return }
        defaults.set(data, forKey: SettingsKey.lastWeatherReading)
    }
}
