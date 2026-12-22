//
//  WeatherReadingStoreTests+Stored.swift
//  OpenHikesTests
//
//  The stored bytes themselves: which are refused, and what a unit read back
//  from them prints as.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension WeatherReadingStoreTests {
    /// What 1.8.1 stored, about each of the three subjects, spelled by hand:
    /// today's types cannot write it.
    nonisolated private static let readingsStoredBy181 = [
        #""subjectKind": "me""#,
        #""subjectKind": "place", "placeName": "Budapest""#,
        #""subjectKind": "trail", "placeName": "Pilis Loop", "hikeID": "0C5A3E2B-6F0D-4B7A-9E55-3D1B2C4A5F60""#,
    ].map { subject in
        """
        {
            \(subject),
            "symbolName": "cloud.sun.fill", "celsius": 12, "conditionDescription": "Partly Cloudy",
            "capturedAt": 801692800, "latitude": 47.4979, "longitude": 19.0402,
            "conditions": {
                "apparentCelsius": 10, "dewPointCelsius": 3, "humidity": 0.8, "cloudCover": 0.4,
                "pressureHectopascals": 1007, "uvIndexValue": 6, "uvCategory": "high",
                "visibilityMeters": 12000, "precipitationMillimetersPerHour": 0,
                "windSpeedMetersPerSecond": 5, "windDirectionDegrees": 225, "windGustMetersPerSecond": 9
            },
            "hourly": [
                { "date": 801691200, "symbolName": "cloud.fill", "celsius": 12, "precipitationChance": 0.1 }
            ],
            "days": [
                {
                    "date": 801655200, "symbolName": "cloud.fill", "highCelsius": 16, "lowCelsius": 4,
                    "precipitationChance": 0.2,
                    "sun": { "sunrise": 801670000, "sunset": 801720000, "civilDusk": 801722000 }
                }
            ],
            "daylight": {
                "sunrise": 801670000, "sunset": 801720000, "civilDusk": 801722000,
                "highCelsius": 16, "lowCelsius": 4
            },
            "alerts": {
                "isWatched": true,
                "summaries": [
                    {
                        "id": "storm-1", "summary": "Storm", "severity": "severe",
                        "detailsURL": "https://weather.example/storm-1", "source": "Met Office"
                    }
                ]
            }
        }
        """
    }

    @Test("a reading 1.8.1 stored is dropped whole, and the next one replaces it", arguments: readingsStoredBy181)
    func aReadingStoredBy181IsDropped(stored: String) throws {
        let defaults = try makeDefaults()
        let data = Data(stored.utf8)
        #expect(throws: Never.self, "precondition: the blob is JSON") { try JSONSerialization.jsonObject(with: data) }
        defaults.set(data, forKey: SettingsKey.lastWeatherReading)
        let store = WeatherReadingStore(defaults: defaults)

        #expect(store.load() == nil)
        let manager = WeatherManager(store: store, widgetPublisher: .inert)
        manager.restoreLastReading()
        #expect(manager.state == .idle)

        let saved = snapshot(celsius: 4)
        store.save(snapshot: saved, subject: .me(budapest))
        #expect(store.load()?.snapshot == saved)
    }

    @Test("a reading about nowhere on Earth is discarded")
    func anInvalidCoordinateIsRefused() throws {
        let defaults = try makeDefaults()
        let store = WeatherReadingStore(defaults: defaults)
        store.save(
            snapshot: snapshot(celsius: 4),
            subject: .me(CLLocationCoordinate2D(latitude: 95, longitude: 19))
        )
        #expect(defaults.data(forKey: SettingsKey.lastWeatherReading) != nil, "precondition: it was stored")

        #expect(store.load() == nil)
    }

    /// A restored unit is one Foundation built from the stored symbol, not
    /// the shared instance the reading was saved with, and the formatters
    /// have to know it all the same.
    @Test("a restored reading prints as it did", arguments: ["en_US", "en_GB", "de_DE", "ja_JP"])
    func aRestoredReadingPrintsAsItDid(identifier: String) throws {
        let defaults = try makeDefaults()
        let store = WeatherReadingStore(defaults: defaults)
        let saved = snapshot(celsius: 4)
        store.save(snapshot: saved, subject: .me(budapest))
        let restored = try #require(store.load()).snapshot

        let locale = Locale(identifier: identifier)
        #expect(printed(restored, in: locale) == printed(saved, in: locale))
    }

    private func printed(_ snapshot: WeatherSnapshot, in locale: Locale) -> [String?] {
        let conditions = snapshot.conditions
        return [
            snapshot.formattedTemperature(locale: locale),
            snapshot.spokenTemperature(locale: locale),
            WeatherReadingFormat.temperature(conditions.apparentTemperature, width: .narrow, locale: locale),
            WeatherReadingFormat.temperature(conditions.dewPoint, width: .narrow, locale: locale),
            WeatherReadingFormat.pressure(conditions.pressure, locale: locale),
            WeatherReadingFormat.visibility(conditions.visibility, locale: locale),
            WeatherReadingFormat.precipitation(conditions.precipitationIntensity, locale: locale),
            WeatherReadingFormat.windSpeed(conditions.wind.speed, locale: locale),
            WeatherReadingFormat.windDirection(conditions.wind.direction),
            conditions.wind.gust.map { WeatherReadingFormat.windSpeed($0, locale: locale) },
        ]
    }
}
