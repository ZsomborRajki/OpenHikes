//
//  WeatherSkyTests+Today.swift
//  OpenHikesTests
//
//  The sky of a sheet opened over an old reading. The sun's times decide day
//  or night, and they are those of the day in progress, which the *Daylight*
//  card draws. The moon in the reading's symbol is last night's, and the
//  sunset of the day it was taken on has passed on every later one, so by
//  either the sky would be a night until the next reading came.
//
//  Each sky here is asked for as the sheet asks: the week trimmed to the
//  moment, ``WeatherToday`` out of that, and the sky from both.
//

import Foundation
@testable import OpenHikes
import Testing

extension WeatherSkyTests {
    private static let vienna = "Europe/Vienna"
    /// Eight hours ahead of ``vienna`` in November.
    private static let tokyo = "Asia/Tokyo"
    private static let cloudy = "cloud.fill"
    private static let clearNight = "moon.stars.fill"
    private static let clearDay = "sun.max.fill"

    private struct DrawnSheet {
        let sky: WeatherSky
        let today: WeatherToday?

        /// Whether the *Daylight* card's curve has the sun up. No card has
        /// no sun on it.
        func cardHasSunUp(at date: Date) -> Bool {
            today.flatMap { WeatherSunPath($0.daylight) }?.isUp(at: date) ?? false
        }
    }

    private static func calendar(_ zone: String = vienna) throws -> Calendar {
        WeatherForecastDay.calendar(in: try #require(TimeZone(identifier: zone)))
    }

    private static let year = 2026
    private static let eveningHour = 21
    private static let duskMinute = 55
    private static let firstDay = DateComponents(year: year, month: 11, day: 20)
    private static let evening = DateComponents(hour: eveningHour, minute: 30)
    private static let sunrise = DateComponents(hour: 7, minute: 10)
    private static let sunset = DateComponents(hour: 16, minute: 20)
    private static let civilDusk = DateComponents(hour: 16, minute: duskMinute)

    /// `clock` on the `day`th day from 20 November 2026.
    private static func time(day: Int, _ clock: DateComponents, in calendar: Calendar) throws -> Date {
        let start = try #require(calendar.date(from: firstDay))
        let midnight = try #require(calendar.date(byAdding: .day, value: day, to: start))
        return try #require(calendar.date(byAdding: clock, to: midnight))
    }

    private static func time(day: Int, hour: Int, in calendar: Calendar) throws -> Date {
        try time(day: day, DateComponents(hour: hour), in: calendar)
    }

    /// A reading taken at 21:30 on the first day of its week. The sun rises
    /// at 7:10 and sets at 16:20 on every day of it, in `calendar`'s zone.
    private static func eveningReading(_ symbolName: String, in calendar: Calendar) throws -> WeatherSnapshot {
        let mild = Measurement(value: 8, unit: UnitTemperature.celsius)
        let week = try (0..<WeatherDailyPolicy.horizon).map { day in
            WeatherDaySummary(
                date: try time(day: day, hour: 0, in: calendar),
                symbolName: symbolName,
                highTemperature: mild,
                lowTemperature: mild,
                precipitationChance: 0,
                sunrise: try time(day: day, sunrise, in: calendar),
                sunset: try time(day: day, sunset, in: calendar),
                civilDusk: try time(day: day, civilDusk, in: calendar)
            )
        }
        return WeatherSnapshot(
            symbolName: symbolName,
            temperature: mild,
            conditionDescription: "Cloudy",
            capturedAt: try time(day: 0, evening, in: calendar),
            conditions: .preview,
            days: week
        )
    }

    /// `reading` as the sheet draws it at `now`, its days counted in
    /// `calendar`.
    private static func drawn(_ reading: WeatherSnapshot, asOf now: Date, in calendar: Calendar) -> DrawnSheet {
        let days = WeatherDaySummary.upcoming(in: reading.days, asOf: now, calendar: calendar)
        let today = WeatherToday(week: days, asOf: now, readingTakenAt: reading.capturedAt, calendar: calendar)
        return DrawnSheet(sky: WeatherSky(reading, today: today, asOf: now), today: today)
    }

    @Test("last evening's reading opened at ten in the morning is drawn by day", arguments: [
        ("cloud.fill", "4D6278"),
        ("cloud.rain.fill", "3C4E63"),
        ("cloud.fog.fill", "59636E"),
        ("moon.stars.fill", "1E5FAE"),
        ("cloud.moon.fill", "3A6EA8"),
    ])
    func morningAfter(symbolName: String, zenith: String) throws {
        let calendar = try Self.calendar()
        let now = try Self.time(day: 1, hour: 10, in: calendar)
        let sheet = Self.drawn(try Self.eveningReading(symbolName, in: calendar), asOf: now, in: calendar)

        #expect(sheet.sky.isDaylight)
        #expect(sheet.sky.backdrop.zenith.hasSuffix(zenith))
        #expect(sheet.cardHasSunUp(at: now), "the card under it has the sun up")
    }

    /// The same reading, drawn again and again until the next night: the sky
    /// turns when the card's sun does, and midnight turns nothing. Nor does
    /// what the symbol names.
    @Test("the sky turns at the day's own sunrise and sunset", arguments: [
        (0, 21, 30, false),
        (0, 23, 59, false),
        (1, 0, 0, false),
        (1, 7, 9, false),
        (1, 7, 10, true),
        (1, 16, 19, true),
        (1, 16, 20, false),
        (1, 23, 59, false),
    ])
    func bothEndsOfTheDay(day: Int, hour: Int, minute: Int, isDaylight: Bool) throws {
        let calendar = try Self.calendar()
        let now = try Self.time(day: day, DateComponents(hour: hour, minute: minute), in: calendar)
        for symbolName in [Self.cloudy, Self.clearNight, Self.clearDay] {
            let sheet = Self.drawn(try Self.eveningReading(symbolName, in: calendar), asOf: now, in: calendar)

            #expect(sheet.sky.isDaylight == isDaylight, "\(symbolName)")
            #expect(sheet.cardHasSunUp(at: now) == isDaylight)
        }
    }

    /// Ten in the morning in Tokyo is two at night in Vienna, and Tokyo's
    /// evening is Vienna's noon. The sky is Tokyo's, whichever zone the days
    /// are counted in: the reader's is, until the geocoder has said.
    @Test("a forecast for another zone is lit by the sun there")
    func anotherZone() throws {
        let there = try Self.calendar(Self.tokyo)
        let reader = try Self.calendar()
        let reading = try Self.eveningReading(Self.cloudy, in: there)
        let morning = try Self.time(day: 1, hour: 10, in: there)
        let afterDark = try Self.time(day: 1, hour: 20, in: there)
        #expect(reader.component(.hour, from: morning) == 2)
        #expect(reader.component(.hour, from: afterDark) == 12)

        for calendar in [there, reader] {
            #expect(Self.drawn(reading, asOf: morning, in: calendar).sky.isDaylight)
            #expect(Self.drawn(reading, asOf: afterDark, in: calendar).sky.isDaylight == false)
        }
    }

    /// Days later the week still has the day in progress. Once it has run
    /// out there is no sun to ask, so the sheet has no *Daylight* card and
    /// the sky is a day, at an hour when the reading's own light says night.
    @Test("a reading days old is lit by its week, and by day once that has ended")
    func daysOld() throws {
        let calendar = try Self.calendar()
        let reading = try Self.eveningReading(Self.cloudy, in: calendar)
        let lastDay = WeatherDailyPolicy.horizon - 1
        let lastNoon = try Self.time(day: lastDay, hour: 12, in: calendar)
        let lastNight = try Self.time(day: lastDay, hour: 22, in: calendar)
        let afterTheWeek = try Self.time(day: lastDay + 1, hour: 22, in: calendar)

        #expect(Self.drawn(reading, asOf: lastNoon, in: calendar).sky.isDaylight)
        #expect(Self.drawn(reading, asOf: lastNight, in: calendar).sky.isDaylight == false)

        let ended = Self.drawn(reading, asOf: afterTheWeek, in: calendar)
        #expect(ended.today == nil)
        #expect(ended.sky.isDaylight)
    }
}
