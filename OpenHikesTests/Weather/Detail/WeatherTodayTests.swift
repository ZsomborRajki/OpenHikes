//
//  WeatherTodayTests.swift
//  OpenHikesTests
//
//  The weather sheet's head gives today's high and low, its days panel
//  names a row *Today* and marks the reading's temperature on its bar, and
//  its *Daylight* card gives the day's sun. All three read ``WeatherToday``,
//  which is what keeps them on one day after midnight, while the newest
//  reading is still yesterday's.
//
//  Built through a `Calendar` in a fixed zone, because the assertions are
//  about which day an instant falls in, and a flat 86,400 seconds is not a
//  day the morning the clocks change.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Weather today")
struct WeatherTodayTests {
    private static let zone = "Europe/Vienna"
    /// Eight hours ahead of ``zone`` in November, so its days begin while
    /// Vienna's afternoon is still under way.
    private static let aheadZone = "Asia/Tokyo"

    private func calendar(_ zone: String = Self.zone) throws -> Calendar {
        WeatherForecastDay.calendar(in: try #require(TimeZone(identifier: zone)))
    }

    /// A week from 20 November 2026, each day dated at midnight in
    /// `calendar`'s zone, each high a degree warmer than the day before so a
    /// row read from the wrong day shows it. The sun rises at 7:10, sets at
    /// 16:20 and leaves at 16:55 on each, there.
    private func week(in calendar: Calendar) throws -> [WeatherDaySummary] {
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 20)))
        return try (0..<WeatherDailyPolicy.horizon).map { offset in
            let day = try #require(calendar.date(byAdding: .day, value: offset, to: start))
            let moment = { (hour: Int, minute: Int) throws -> Date in
                try #require(calendar.date(byAdding: DateComponents(hour: hour, minute: minute), to: day))
            }
            return WeatherDaySummary(
                date: day,
                symbolName: "cloud.sun.fill",
                highTemperature: Measurement(value: Double(10 + offset), unit: UnitTemperature.celsius),
                lowTemperature: Measurement(value: Double(offset), unit: UnitTemperature.celsius),
                precipitationChance: 0,
                sunrise: try moment(7, 10),
                sunset: try moment(16, 20),
                civilDusk: try moment(16, 55)
            )
        }
    }

    /// `hour`:`minute` on the `day`th day of ``week(in:)``.
    private func time(day: Int, hour: Int, minute: Int, in calendar: Calendar) throws -> Date {
        try #require(
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 20 + day, hour: hour, minute: minute))
        )
    }

    @Test("a reading taken today is today's, and marked on its bar")
    func readingTakenToday() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let now = try time(day: 2, hour: 11, minute: 5, in: calendar)
        let takenAt = try time(day: 2, hour: 10, minute: 55, in: calendar)

        let today = try #require(
            WeatherToday(week: week, asOf: now, readingTakenAt: takenAt, calendar: calendar)
        )
        #expect(today.day == week[2])
        #expect(today.holdsReading)
    }

    /// The case the type exists for. The days panel has moved on to the new
    /// day; the head moves with it, and the reading, which is still
    /// yesterday's, is not set on the new day's bar.
    @Test("after midnight, yesterday's reading is not today's")
    func readingFromYesterday() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let takenAt = try time(day: 0, hour: 23, minute: 50, in: calendar)
        let now = try time(day: 1, hour: 0, minute: 10, in: calendar)
        let drawn = WeatherDaySummary.upcoming(in: week, asOf: now, calendar: calendar)

        let today = try #require(
            WeatherToday(week: drawn, asOf: now, readingTakenAt: takenAt, calendar: calendar)
        )
        #expect(today.day == week[1], "the head gives the day the Today row gives")
        #expect(!today.holdsReading, "yesterday's 23:50 is not where today stands")
    }

    /// The sheet hands over the week it has already trimmed, but the answer
    /// does not lean on that: today is the day the moment falls in.
    @Test("today is the day the moment falls in, trimmed week or not")
    func untrimmedWeek() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let takenAt = try time(day: 0, hour: 23, minute: 50, in: calendar)
        let now = try time(day: 1, hour: 0, minute: 10, in: calendar)

        let today = try #require(
            WeatherToday(week: week, asOf: now, readingTakenAt: takenAt, calendar: calendar)
        )
        #expect(today.day == week[1])
        #expect(!today.holdsReading)
    }

    /// A day lasts until the next one starts, and not a second longer.
    @Test("a reading taken in the last minute of the day is that day's")
    func lastMinute() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let lastMinute = try time(day: 3, hour: 23, minute: 59, in: calendar)
        let midnight = try time(day: 4, hour: 0, minute: 0, in: calendar)

        let before = try #require(
            WeatherToday(week: week, asOf: lastMinute, readingTakenAt: lastMinute, calendar: calendar)
        )
        #expect(before.day == week[3])
        #expect(before.holdsReading)

        let after = try #require(
            WeatherToday(week: week, asOf: midnight, readingTakenAt: lastMinute, calendar: calendar)
        )
        #expect(after.day == week[4])
        #expect(!after.holdsReading)
    }

    /// The case #1714 was filed about. The reading was taken at 23:50 and
    /// the refresh after midnight failed: the sun the card draws is the new
    /// day's, and so is the light left to count, rather than last evening's
    /// sunset and no count at all.
    @Test("after midnight, the light is the new day's")
    func lightAfterMidnight() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let takenAt = try time(day: 0, hour: 23, minute: 50, in: calendar)
        let now = try time(day: 1, hour: 0, minute: 10, in: calendar)
        let drawn = WeatherDaySummary.upcoming(in: week, asOf: now, calendar: calendar)

        let today = try #require(
            WeatherToday(week: drawn, asOf: now, readingTakenAt: takenAt, calendar: calendar)
        )
        #expect(today.daylight == week[1].daylight)
        let newDusk = try #require(week[1].daylight.civilDusk)
        #expect(
            today.daylight.remainingLight(asOf: now) == newDusk.timeIntervalSince(now),
            "the light is counted towards the new day's dusk"
        )
    }

    /// A forecast for somewhere further east reaches its midnight while the
    /// reader's afternoon is still under way. Its new day is the one in
    /// progress there, and its light is that day's — whichever zone the
    /// sheet's calendar is in yet, since it is asked only when the last day
    /// ends.
    @Test("a forecast past its midnight before the reader's gives its new day's light")
    func lightAheadOfTheReader() throws {
        let ahead = try calendar(Self.aheadZone)
        let week = try week(in: ahead)
        let takenAt = try time(day: 0, hour: 23, minute: 50, in: ahead)
        let now = try time(day: 1, hour: 0, minute: 10, in: ahead)
        let reader = try calendar()
        #expect(
            reader.isDate(now, inSameDayAs: takenAt),
            "still the same afternoon where the reader is"
        )

        for calendar in [ahead, reader] {
            let drawn = WeatherDaySummary.upcoming(in: week, asOf: now, calendar: calendar)
            let today = try #require(
                WeatherToday(week: drawn, asOf: now, readingTakenAt: takenAt, calendar: calendar)
            )
            #expect(today.daylight == week[1].daylight)
            #expect(today.daylight.remainingLight(asOf: now) != nil)
        }
    }

    /// A week that has not begun yet, or one that has ended, has no today:
    /// the head then gives no range rather than one from another day, and
    /// the sheet no light.
    @Test("no day in progress, no today")
    func noDayInProgress() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let dayBefore = try time(day: -1, hour: 12, minute: 0, in: calendar)
        let weekAfter = try time(day: WeatherDailyPolicy.horizon, hour: 12, minute: 0, in: calendar)

        #expect(WeatherToday(week: week, asOf: dayBefore, readingTakenAt: dayBefore, calendar: calendar) == nil)
        #expect(WeatherToday(week: week, asOf: weekAfter, readingTakenAt: weekAfter, calendar: calendar) == nil)
        #expect(WeatherToday(week: [], asOf: dayBefore, readingTakenAt: dayBefore, calendar: calendar) == nil)
    }
}
