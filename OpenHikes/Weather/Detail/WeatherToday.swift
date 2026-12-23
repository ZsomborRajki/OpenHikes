//
//  WeatherToday.swift
//  OpenHikes
//
//  The day the weather sheet calls today.
//
//  Nothing in ``WeatherManager`` expires, so a reading taken at 23:50 can
//  still be the newest at 00:10. What is drawn of the forecast is therefore
//  worked out as it is drawn: the hours and days are trimmed again
//  (``WeatherDaySummary/upcoming(in:asOf:calendar:)``), and today is the day
//  in progress then, not the one the reading was taken on.
//
//  The head's range, the *Today* row, the *Daylight* card and the sky
//  (``WeatherSky``) all read this one value, so they cannot disagree.
//

import Foundation

nonisolated struct WeatherToday: Equatable, Sendable {
    let day: WeatherDaySummary
    /// Whether the reading was taken during ``day``. Only then does its
    /// temperature belong on the day's bar.
    let holdsReading: Bool

    var daylight: WeatherDaylight {
        day.daylight
    }

    /// `nil` when no day of `week` is in progress as of `date`.
    init?(week: [WeatherDaySummary], asOf date: Date, readingTakenAt takenAt: Date, calendar: Calendar) {
        let starts = week.map(\.date)
        guard let index = WeatherForecastDay.index(containing: date, startingAt: starts, calendar: calendar) else {
            return nil
        }
        day = week[index]
        holdsReading = WeatherForecastDay.index(containing: takenAt, startingAt: starts, calendar: calendar) == index
    }
}
