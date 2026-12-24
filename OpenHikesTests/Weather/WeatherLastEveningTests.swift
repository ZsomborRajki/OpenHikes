//
//  WeatherLastEveningTests.swift
//  OpenHikesTests
//
//  What a reading asked for after midnight still knows of last evening's sun.
//  ``Place`` answers as WeatherKit's documentation says
//  `daily(startDate:endDate:)` does: with the days whose midnight there is in
//  the span, and no more than ten.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Last evening's light in a reading taken after midnight")
struct WeatherLastEveningTests {
    private static let minute: TimeInterval = 60

    /// When the evening's sun rises and sets, and its light goes, in minutes
    /// from the midnight after it.
    struct Sun {
        var rises: Double?
        var sets: Double?
        var dusk: Double?
    }

    /// Days in one zone, the evening's before the midnight the test is about,
    /// and each high a degree warmer than the one before.
    private struct Place {
        private static let mostDays = 10
        private static let evening = 9

        let calendar: Calendar
        private let days: [WeatherDaySummary]

        init(_ zone: String, evening: DateComponents, sun: Sun) throws {
            let local = WeatherForecastDay.calendar(in: try #require(TimeZone(identifier: zone)))
            let first = try #require(local.date(from: evening))
            let starts = try (0..<30).map { offset in
                try #require(local.date(byAdding: .day, value: offset - Self.evening, to: first))
            }
            let midnight = starts[Self.evening + 1]
            let time = { (minutes: Double?) in minutes.map { midnight.addingTimeInterval($0 * minute) } }
            days = starts.enumerated().map { offset, start in
                let isEvening = offset == Self.evening
                return WeatherDaySummary(
                    date: start,
                    symbolName: "sun.max.fill",
                    highTemperature: Measurement(value: Double(offset), unit: UnitTemperature.celsius),
                    lowTemperature: Measurement(value: 0, unit: UnitTemperature.celsius),
                    precipitationChance: 0,
                    sunrise: isEvening ? time(sun.rises) : start.addingTimeInterval(170 * minute),
                    sunset: isEvening ? time(sun.sets) : start.addingTimeInterval(1430 * minute),
                    civilDusk: isEvening ? time(sun.dusk) : nil
                )
            }
            calendar = local
        }

        var evening: WeatherDaySummary { days[Self.evening] }
        /// The seven days a reading asked for after midnight lists.
        var week: [WeatherDaySummary] { Array(days[(Self.evening + 1)...].prefix(7)) }

        func afterMidnight(_ minutes: Double) -> Date {
            days[Self.evening + 1].date.addingTimeInterval(minutes * minute)
        }

        func reading(askedAt now: Date, takenAt: Date, by reader: Calendar) -> WeatherSnapshot {
            let span = WeatherDailyPolicy.spanToAsk(at: now)
            let answer = days.filter { span.contains($0.date) }.prefix(Self.mostDays)
            return .clear(
                celsius: 12,
                takenAt: takenAt,
                days: WeatherDaySummary.kept(of: Array(answer), asOf: now, calendar: reader)
            )
        }
    }

    private func calendar(_ zone: String) throws -> Calendar {
        WeatherForecastDay.calendar(in: try #require(TimeZone(identifier: zone)))
    }

    /// Asked for at 0:20, with a sunset at 0:40. Santiago's sun never does
    /// that, but its clocks change at that midnight: in April the evening has
    /// 25 hours, and in September the new day begins at 1:00.
    @Test("the sun stays up until last evening's sunset, and all else is as without that evening", arguments: [
        ("Atlantic/Reykjavik", DateComponents(year: 2026, month: 6, day: 20)),
        ("America/Nome", DateComponents(year: 2026, month: 6, day: 20)),
        ("Antarctica/Rothera", DateComponents(year: 2026, month: 1, day: 10)),
        ("America/Santiago", DateComponents(year: 2026, month: 4, day: 4)),
        ("America/Santiago", DateComponents(year: 2026, month: 9, day: 5)),
    ], ["Atlantic/Reykjavik", "Pacific/Honolulu", "Pacific/Kiritimati"])
    func sunStillUp(place: (zone: String, evening: DateComponents), readerZone: String) throws {
        let there = try Place(place.zone, evening: place.evening, sun: Sun(rises: -1270, sets: 40))
        let reader = try calendar(readerZone)

        // An answer can be a little old, and so from before midnight.
        for takenAt in [there.afterMidnight(20), there.afterMidnight(-2)] {
            let reading = there.reading(askedAt: there.afterMidnight(20), takenAt: takenAt, by: reader)
            let without = WeatherSnapshot.clear(celsius: 12, takenAt: takenAt, days: there.week)

            for (minutes, isUp) in [(20.0, true), (30, true), (39, true), (40, false), (60, false)] {
                let now = there.afterMidnight(minutes)
                for calendar in [reader, there.calendar] {
                    let today = try #require(WeatherToday(reading, asOf: now, calendar: calendar))
                    #expect(today.daylight == (isUp ? there.evening : there.week[0]).daylight, "\(minutes) minutes in")
                    #expect(WeatherSky(reading, today: today, asOf: now).isDaylight == isUp)

                    let plain = try #require(WeatherToday(without, asOf: now, calendar: calendar))
                    #expect(today.day == plain.day)
                    #expect(today.holdsReading == plain.holdsReading)
                    #expect(WeatherDaySummary.upcoming(in: reading.days, asOf: now, calendar: calendar) == there.week)
                }
            }
        }
    }

    @Test("a reading keeps last evening only while its light lasts", arguments: [
        (evening: Sun(rises: -1270, sets: 21), isKept: true),
        (evening: Sun(rises: -1270, sets: 20), isKept: false),
        (evening: Sun(rises: -1210, sets: -70, dusk: 25), isKept: true),
        (evening: Sun(rises: -1020, sets: -300, dusk: -260), isKept: false),
        // The last night of the midnight sun has no sunrise before it, its
        // other nights no sunset, and a polar night neither.
        (evening: Sun(sets: 40), isKept: true),
        (evening: Sun(rises: -1365), isKept: false),
        (evening: Sun(), isKept: false),
    ])
    func keptWhileItsLightLasts(evening: Sun, isKept: Bool) throws {
        let there = try Place("Europe/Oslo", evening: DateComponents(year: 2026, month: 7, day: 20), sun: evening)
        let now = there.afterMidnight(20)
        let reading = there.reading(askedAt: now, takenAt: now, by: there.calendar)

        #expect(reading.days == (isKept ? [there.evening] : []) + there.week)
        let today = try #require(WeatherToday(reading, asOf: now, calendar: there.calendar))
        #expect(today.daylight == (isKept ? there.evening : there.week[0]).daylight)
    }

    /// A light can last until noon at the very most: the sunset is the first
    /// after a solar noon that is itself on the evening's day.
    @Test("the span asked for holds the week and last evening's day, and no more than a request gives", arguments: [
        "Atlantic/Reykjavik", "America/Nome", "America/Santiago", "Antarctica/McMurdo",
        // Two hours forward and back, and half an hour.
        "Antarctica/Troll", "Australia/Lord_Howe",
    ])
    func spanHoldsTheDays(zone: String) throws {
        let calendar = try calendar(zone)
        let first = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let midnights = try (0..<385).map { try #require(calendar.date(byAdding: .day, value: $0, to: first)) }

        for day in 10..<375 {
            let end = midnights[day + 1].timeIntervalSince(midnights[day]) / Self.minute
            for minutes in [0, 1, 20, 720, end - 1] {
                let span = WeatherDailyPolicy.spanToAsk(at: midnights[day].addingTimeInterval(minutes * Self.minute))
                let needed = midnights[(minutes <= 720 ? day - 1 : day)...(day + 6)]
                #expect(needed.allSatisfy(span.contains), "\(minutes) minutes into day \(day)")
                #expect(midnights.count(where: span.contains) <= 10)
            }
        }
    }
}
