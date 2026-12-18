//
//  LibraryHistoryRowFiguresTests.swift
//  OpenHikesTests
//
//  What a row of the library's *History* says under its trail's name, drawn
//  and spoken: see `LibraryHistoryRowFigures.swift`.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Library history row figures")
struct LibraryHistoryRowFiguresTests {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    /// Roads signed in kilometres, and English.
    private static let ireland = Locale(identifier: "en_IE")
    /// Roads signed in miles.
    private static let unitedStates = Locale(identifier: "en_US")

    /// Saturday 12 December 2026, at `hour` in UTC.
    private static func saturday(at hour: Int = 9) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: hour, minute: 30)) ?? .distantPast
    }

    private static func entry(
        on date: Date = saturday(),
        meters: Double = 8200,
        seconds: TimeInterval = 2 * 3600 + 10 * 60,
        covering fraction: Double? = nil
    ) -> LibraryHistory.Entry {
        LibraryHistory.Entry(
            hikeID: UUID(),
            date: date,
            distanceMeters: meters,
            seconds: seconds,
            walk: fraction.map { LibraryHistory.Entry.Walk(id: UUID(), coveredFraction: $0) }
        )
    }

    private static func figures(
        _ entry: LibraryHistory.Entry,
        calendar: Calendar = utc,
        locale: Locale = ireland
    ) -> LibraryHistoryRowFigures {
        LibraryHistoryRowFigures(entry: entry, calendar: calendar, locale: locale)
    }

    @Test("A row says its day, how far and how long")
    func aRowSaysItsDayItsDistanceAndItsTime() {
        let figures = Self.figures(Self.entry())
        #expect(figures.subtitle == "Sat 12 · 8.2 km · 2h 10m")
    }

    /// The month is the section's header, so the drawn line leaves it out,
    /// and VoiceOver, which may land on a row from anywhere, is told it.
    @Test("A row is spoken with its date in full, and in words")
    func aRowIsSpokenInWords() {
        let figures = Self.figures(Self.entry())
        #expect(figures.spokenSubtitle == "Saturday 12 December 2026, 8.2 kilometres, 2 hours, 10 minutes")
    }

    @Test("The distance is in the unit the hiker's roads are signed in")
    func theDistanceFollowsTheLocale() {
        let figures = Self.figures(Self.entry(), locale: Self.unitedStates)
        #expect(figures.subtitle == "Sat 12 · 5.1 mi · 2h 10m")
    }

    /// The ring at the row's end is hidden from VoiceOver, as every row's
    /// mark is, so the spoken line is the only place a walk's coverage is
    /// said. The drawn line leaves it to the ring.
    @Test("A walk along a trail is spoken with how much of it was covered")
    func aWalkSaysHowMuchOfItsTrailItCovered() {
        let figures = Self.figures(Self.entry(meters: 4100, seconds: 45 * 60, covering: 0.67))
        #expect(figures.subtitle == "Sat 12 · 4.1 km · 45m")
        #expect(
            figures.spokenSubtitle == "Saturday 12 December 2026, 4.1 kilometres, 45 minutes, 67 percent hiked"
        )
    }

    @Test("A recording is not spoken with a percentage")
    func aRecordingSaysNoPercentage() {
        #expect(!Self.figures(Self.entry()).spokenSubtitle.contains("percent"))
    }

    /// A file whose stamps span no time at all still counts as walked. Its
    /// row says a day and a distance, and no "0s".
    @Test("An activity with no time says none")
    func anActivityWithNoTimeSaysNone() {
        let figures = Self.figures(Self.entry(seconds: 0))
        #expect(figures.subtitle == "Sat 12 · 8.2 km")
        #expect(figures.spokenSubtitle == "Saturday 12 December 2026, 8.2 kilometres")
    }

    /// A row's day is read in the calendar its month was cut by, or a walk
    /// late on the last evening of a month would stand under that month's
    /// header and say the first.
    @Test("The day is the day in the history's calendar")
    func theDayIsTheCalendarsDay() throws {
        var helsinki = Self.utc
        helsinki.timeZone = try #require(TimeZone(identifier: "Europe/Helsinki"))
        let late = Self.entry(on: Self.saturday(at: 23))
        #expect(Self.figures(late).subtitle.hasPrefix("Sat 12 · "))
        #expect(Self.figures(late, calendar: helsinki).subtitle.hasPrefix("Sun 13 · "))
    }
}
