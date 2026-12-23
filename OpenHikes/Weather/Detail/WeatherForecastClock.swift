//
//  WeatherForecastClock.swift
//  OpenHikes
//
//  The clock a forecast is read on: its hours, the day's light and the names
//  of its days, drawn and spoken alike.
//
//  The zone is the forecast's, the locale and the hour cycle the reader's. It
//  is the zone and not today's offset, because the forecast can cross a
//  daylight-saving change.
//
//  The reader's zone is a parameter so that a suite can pin it: on a machine
//  in Berlin, a Berlin forecast passes with its zone ignored.
//

import Foundation

nonisolated struct WeatherForecastClock: Sendable {
    var forecastZone: TimeZone?
    var locale: Locale = .autoupdatingCurrent
    var readerZone: TimeZone = .autoupdatingCurrent

    /// The forecast's zone, and the reader's until the geocoder has said it
    /// (``WeatherPlaceNaming``).
    var zone: TimeZone { forecastZone ?? readerZone }

    func hour(_ date: Date) -> String {
        date.formatted(style().hour())
    }

    func time(_ date: Date) -> String {
        date.formatted(style(time: .shortened))
    }

    private func style(time: Date.FormatStyle.TimeStyle = .omitted) -> Date.FormatStyle {
        Date.FormatStyle(date: .omitted, time: time, locale: locale, timeZone: zone)
    }
}

// MARK: - The names of its days

nonisolated extension WeatherForecastClock {
    /// The day's name as its row draws it, or "Today".
    ///
    /// In `timeZone`, the forecast's, because `date` is midnight there: read
    /// in Berlin, Tokyo's Friday is still Thursday.
    static func weekday(_ date: Date, isToday: Bool, in timeZone: TimeZone) -> String {
        isToday ? today : date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated))
    }

    /// The same day spelled out, for VoiceOver.
    static func spokenWeekday(_ date: Date, isToday: Bool, in timeZone: TimeZone) -> String {
        isToday ? today : date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.wide))
    }

    private static var today: String {
        String(localized: "Today", comment: "The first row of the daily forecast")
    }
}

extension WeatherDetailView {
    func forecastClock(
        locale: Locale = .autoupdatingCurrent,
        readerZone: TimeZone = .autoupdatingCurrent
    ) -> WeatherForecastClock {
        WeatherForecastClock(forecastZone: weather.forecastTimeZone, locale: locale, readerZone: readerZone)
    }
}
