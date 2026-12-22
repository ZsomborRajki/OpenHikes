//
//  WeatherDaylightTests.swift
//  OpenHikesTests
//
//  The daylight half of a reading, and the places where the honest answer is
//  "there isn't one".
//
//  The mapping from WeatherKit is not reachable from here, because building a
//  `Forecast<DayWeather>` needs WeatherKit to have answered. What this covers
//  is the value itself and the round trip through ``WeatherReadingStore``,
//  which is where a stored reading is either kept or thrown away.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Weather daylight")
struct WeatherDaylightTests {
    private static let noon = Date(timeIntervalSince1970: 1_780_000_000)
    private static let anHour: TimeInterval = 3600

    private static func daylight(
        sunset: Date? = nil,
        civilDusk: Date? = nil
    ) -> WeatherDaylight {
        WeatherDaylight(sunrise: nil, sunset: sunset, civilDusk: civilDusk)
    }

    private static func day(
        sunrise: Date? = nil,
        sunset: Date? = nil,
        civilDusk: Date? = nil
    ) -> WeatherDaySummary {
        WeatherDaySummary(
            date: noon.addingTimeInterval(-12 * anHour),
            symbolName: "cloud.sun.fill",
            highTemperature: Measurement(value: 16, unit: UnitTemperature.celsius),
            lowTemperature: Measurement(value: 4, unit: UnitTemperature.celsius),
            precipitationChance: 0,
            sunrise: sunrise,
            sunset: sunset,
            civilDusk: civilDusk
        )
    }

    private static func snapshot(days: [WeatherDaySummary]) -> WeatherSnapshot {
        WeatherSnapshot(
            symbolName: "cloud.sun.fill",
            temperature: Measurement(value: 12, unit: UnitTemperature.celsius),
            conditionDescription: "Partly Cloudy",
            capturedAt: noon,
            conditions: .preview,
            days: days
        )
    }

    // MARK: Where there is no sun

    /// Above the Arctic Circle in June there is no sunset, and in December no
    /// sunrise. Those are hiking destinations rather than edge cases — see
    /// ``WeatherDaylight``.
    @Test("a day with no sunrise, sunset or dusk has no daylight to draw")
    func polarDayHasNothingToDraw() {
        #expect(!Self.daylight().hasDaylightTimes)
    }

    @Test("any one of the three is enough to draw the section")
    func oneTimeIsEnough() {
        #expect(Self.daylight(sunset: Self.noon).hasDaylightTimes)
        #expect(Self.daylight(civilDusk: Self.noon).hasDaylightTimes)
        #expect(
            WeatherDaylight(sunrise: Self.noon, sunset: nil, civilDusk: nil)
                .hasDaylightTimes
        )
    }

    /// The high and low are a statement about the day rather than about the
    /// light, so a day carrying only those has nothing for this section.
    @Test("temperatures alone are not daylight")
    func temperaturesAreNotDaylight() {
        #expect(!Self.day().daylight.hasDaylightTimes)
    }

    // MARK: How much light is left

    @Test("light remaining counts towards civil dusk, not sunset")
    func countsTowardsDusk() throws {
        let daylight = Self.daylight(
            sunset: Self.noon.addingTimeInterval(Self.anHour),
            civilDusk: Self.noon.addingTimeInterval(2 * Self.anHour)
        )

        let remaining = try #require(daylight.remainingLight(asOf: Self.noon))

        #expect(remaining == 2 * Self.anHour, "dusk is what ends the walk")
    }

    /// "−40 minutes of daylight" is not a thing to put on a screen. The row
    /// disappears and the times themselves are what remain.
    @Test("a dusk already past reports nothing rather than a negative")
    func refusesANegativeInterval() {
        let daylight = Self.daylight(civilDusk: Self.noon.addingTimeInterval(-Self.anHour))

        #expect(daylight.remainingLight(asOf: Self.noon) == nil)
    }

    @Test("a day with no dusk has no interval to report")
    func noDuskNoInterval() {
        #expect(Self.daylight(sunset: Self.noon).remainingLight(asOf: Self.noon) == nil)
    }

    // MARK: Surviving a relaunch

    @Test("a stored reading keeps its day's light across a relaunch")
    func daylightSurvivesTheStore() throws {
        let defaults = try #require(UserDefaults(suiteName: "daylight-\(UUID().uuidString)"))
        let store = WeatherReadingStore(defaults: defaults)
        let day = Self.day(
            sunrise: Self.noon,
            sunset: Self.noon.addingTimeInterval(Self.anHour),
            civilDusk: Self.noon.addingTimeInterval(2 * Self.anHour)
        )

        store.save(snapshot: Self.snapshot(days: [day]), subject: .uiTestFixtureSubject)
        let restored = try #require(store.load())

        #expect(restored.snapshot.days.first?.daylight == day.daylight)
        #expect(day.daylight.hasDaylightTimes)
    }

    /// What a provider with no daily data for the point answers.
    @Test("a reading with no day still restores, with no light")
    func anAbsentDaylightStillRestores() throws {
        let defaults = try #require(UserDefaults(suiteName: "daylight-\(UUID().uuidString)"))
        let store = WeatherReadingStore(defaults: defaults)

        store.save(snapshot: Self.snapshot(days: []), subject: .uiTestFixtureSubject)
        let restored = try #require(store.load())

        #expect(restored.snapshot.days.first?.daylight == nil)
        #expect(restored.snapshot.conditionDescription == "Partly Cloudy")
    }
}
