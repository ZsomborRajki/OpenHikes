//
//  WeatherReadingStore.swift
//  OpenHikes
//
//  The last reading, carried across launches.
//
//  Not a cache in any useful sense — it holds exactly one reading and the app
//  refreshes it within seconds of launching. What it buys is the first of
//  those seconds. Without it a cold launch draws no badge at all until a
//  location arrives *and* a network round trip returns, which on a trailhead
//  with one bar is long enough that the feature reads as missing; with it the
//  badge is on screen immediately, dimmed by the same staleness rule that
//  governs a live reading, and is replaced the moment a real one lands.
//
//  **A blob this build cannot read is re-fetched, not migrated.** There is no
//  version field and there is deliberately no decoding branch for an older
//  shape: `load()` returns `nil`, the badge is absent for the few seconds
//  until WeatherKit answers, and the next save writes the current shape. That
//  is the whole cost of adding a field here, and it is the *Schema and
//  migration policy* answer rather than a shortcut — a reading is disposable
//  by construction, since the thing being stored is already stale enough to
//  dim within the hour.
//
//  Stored as one JSON blob in `UserDefaults` rather than in either SwiftData
//  store. It is device state, not a hike, so it does not belong in the
//  mirrored store; and it is one small value written a few times an hour,
//  which is what `UserDefaults` is for. ``HikeLocalState`` exists for the
//  device-specific things that are genuinely records.
//

import Foundation

/// A reading and the subject it was requested for, kept together in memory
/// and across launches so a moving focus cannot relocate the forecast.
nonisolated struct StoredWeatherReading: Codable, Sendable {
    let snapshot: WeatherSnapshot
    let subject: WeatherSubject
}

/// Reads and writes the one persisted reading.
///
/// Main-actor isolated by the module's default, which is where both its
/// callers are: ``WeatherManager`` loads once in
/// ``WeatherManager/restoreLastReading()``, after the first frame, and saves
/// on each successful fetch. `UserDefaults` is not `Sendable`, so a `nonisolated`
/// version of this would have to launder it — and there is nothing here that
/// wants to run anywhere else.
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
