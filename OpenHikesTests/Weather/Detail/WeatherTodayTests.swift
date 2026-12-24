//
//  WeatherTodayTests.swift
//  OpenHikesTests
//
//  The weather sheet's head gives today's high and low, its days panel
//  names a row *Today* and marks the reading's temperature on its bar, and
//  its *Daylight* card gives the day's sun. All three read ``WeatherToday``,
//  which is what keeps them on one day after midnight, while the newest
//  reading is still yesterday's. Only the light can be a day behind: a sun
//  that is still up after midnight is last evening's.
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
            WeatherToday(.clear(celsius: 12, takenAt: takenAt, days: week), asOf: now, calendar: calendar)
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

        let today = try #require(
            WeatherToday(.clear(celsius: 12, takenAt: takenAt, days: week), asOf: now, calendar: calendar)
        )
        #expect(today.day == week[1], "the head gives the day the Today row gives")
        #expect(!today.holdsReading, "yesterday's 23:50 is not where today stands")
    }

    /// A day lasts until the next one starts, and not a second longer.
    @Test("a reading taken in the last minute of the day is that day's")
    func lastMinute() throws {
        let calendar = try calendar()
        let week = try week(in: calendar)
        let lastMinute = try time(day: 3, hour: 23, minute: 59, in: calendar)
        let midnight = try time(day: 4, hour: 0, minute: 0, in: calendar)

        let reading = WeatherSnapshot.clear(celsius: 12, takenAt: lastMinute, days: week)
        let before = try #require(WeatherToday(reading, asOf: lastMinute, calendar: calendar))
        #expect(before.day == week[3])
        #expect(before.holdsReading)

        let after = try #require(WeatherToday(reading, asOf: midnight, calendar: calendar))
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

        let today = try #require(
            WeatherToday(.clear(celsius: 12, takenAt: takenAt, days: week), asOf: now, calendar: calendar)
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
            let today = try #require(
                WeatherToday(.clear(celsius: 12, takenAt: takenAt, days: week), asOf: now, calendar: calendar)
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

        let reading = WeatherSnapshot.clear(celsius: 12, takenAt: dayBefore, days: week)
        #expect(WeatherToday(reading, asOf: dayBefore, calendar: calendar) == nil)
        #expect(WeatherToday(reading, asOf: weekAfter, calendar: calendar) == nil)
        #expect(WeatherToday(.clear(celsius: 12), asOf: dayBefore, calendar: calendar) == nil)
    }
}

// MARK: - A sun still up after midnight

extension WeatherTodayTests {
    private static let minute: TimeInterval = 60

    /// When a day's sun rises and sets, and its light goes, in minutes from the
    /// midnight a test is about.
    struct Sun {
        var rises: Double?
        var sets: Double?
        var dusk: Double?
    }

    /// A reading taken twenty minutes before `midnight`, on two days with the
    /// sun of `evening` and of `next`.
    private func reading(evening: Sun, next: Sun) throws -> (reading: WeatherSnapshot, midnight: Date) {
        let calendar = try calendar()
        let midnight = try time(day: 1, hour: 0, minute: 0, in: calendar)
        let dayBefore = try time(day: 0, hour: 0, minute: 0, in: calendar)
        let days = [(dayBefore, evening), (midnight, next)].map { Self.day(from: $0, sun: $1, midnight: midnight) }
        return (.clear(celsius: 12, takenAt: midnight.addingTimeInterval(-20 * Self.minute), days: days), midnight)
    }

    private static func day(from start: Date, sun: Sun, midnight: Date) -> WeatherDaySummary {
        let moment = { (minutes: Double?) in minutes.map { midnight.addingTimeInterval($0 * minute) } }
        return WeatherDaySummary(
            date: start,
            symbolName: "sun.max.fill",
            highTemperature: Measurement(value: 12, unit: UnitTemperature.celsius),
            lowTemperature: Measurement(value: 6, unit: UnitTemperature.celsius),
            precipitationChance: 0,
            sunrise: moment(sun.rises),
            sunset: moment(sun.sets),
            civilDusk: moment(sun.dusk)
        )
    }

    /// The sun rises at 2:50 and sets forty minutes into the next day. In
    /// Santiago, where it never does, the clocks skip that midnight.
    @Test("until a sunset after midnight the light is last evening's, and the day is the new one", arguments: [
        ("Atlantic/Reykjavik", DateComponents(year: 2026, month: 6, day: 20)),
        ("America/Nome", DateComponents(year: 2026, month: 6, day: 20)),
        ("Antarctica/Rothera", DateComponents(year: 2026, month: 1, day: 10)),
        ("America/Santiago", DateComponents(year: 2026, month: 9, day: 5)),
    ])
    func sunsetAfterMidnight(zone: String, evening: DateComponents) throws {
        let there = try calendar(zone)
        let first = try #require(there.date(from: evening))
        let starts = try (0...3).map { try #require(there.date(byAdding: .day, value: $0, to: first)) }
        let days = zip(starts, starts.dropFirst()).map { start, next in
            Self.day(
                from: start,
                sun: Sun(rises: start.timeIntervalSince(next) / Self.minute + 170, sets: 40),
                midnight: next
            )
        }
        let reading = WeatherSnapshot.clear(
            celsius: 12,
            takenAt: starts[1].addingTimeInterval(-20 * Self.minute),
            days: days
        )

        for (minutes, isUp) in [(0.0, true), (20, true), (39, true), (40, false), (60, false)] {
            let now = starts[1].addingTimeInterval(minutes * Self.minute)
            for calendar in [there, try calendar()] {
                let today = try #require(WeatherToday(reading, asOf: now, calendar: calendar))
                #expect(today.day == days[1])
                #expect(!today.holdsReading)
                #expect(today.daylight == days[isUp ? 0 : 1].daylight, "\(minutes) minutes in")
                #expect(WeatherSunPath(today.daylight)?.isUp(at: now) == isUp)
                #expect(WeatherSky(reading, today: today, asOf: now).isDaylight == isUp)
            }
        }
    }

    /// Where the midnight sun begins or ends, one of the two days has no
    /// sunrise or no sunset. A day that never had a sunset or a dusk has no
    /// evening to wait out.
    @Test("a day without a sunset or a sunrise leaves the light to the right one", arguments: [
        (evening: Sun(sets: 40), next: Sun(rises: 75, sets: 1460), isEvenings: true, isDaylight: true),
        (evening: Sun(rises: -1365, sets: 40), next: Sun(), isEvenings: true, isDaylight: true),
        (evening: Sun(), next: Sun(sets: 1480), isEvenings: false, isDaylight: true),
        (evening: Sun(), next: Sun(rises: 690, sets: 750, dusk: 840), isEvenings: false, isDaylight: false),
    ])
    func missingTimes(evening: Sun, next: Sun, isEvenings: Bool, isDaylight: Bool) throws {
        let (reading, midnight) = try reading(evening: evening, next: next)
        let now = midnight.addingTimeInterval(20 * Self.minute)

        let today = try #require(WeatherToday(reading, asOf: now, calendar: try calendar()))
        #expect(today.day == reading.days[1])
        #expect(today.daylight == reading.days[isEvenings ? 0 : 1].daylight)
        #expect(WeatherSky(reading, today: today, asOf: now).isDaylight == isDaylight)
    }

    @Test("the light left after midnight is counted towards last evening's dusk until that has passed", arguments: [
        Sun(rises: -1210, sets: -70, dusk: 25),
        Sun(rises: -1270, sets: 5, dusk: 25),
    ])
    func duskAfterMidnight(evening: Sun) throws {
        let (reading, midnight) = try reading(evening: evening, next: Sun(rises: 230, sets: 1370, dusk: 1464))
        let left = try [0.0, 10, 24, 25].map { minutes in
            let now = midnight.addingTimeInterval(minutes * Self.minute)
            let today = try #require(WeatherToday(reading, asOf: now, calendar: try calendar()))
            return today.daylight.remainingLight(asOf: now).map { $0 / Self.minute }
        }
        #expect(left == [25, 15, 1, 1439])
    }
}
