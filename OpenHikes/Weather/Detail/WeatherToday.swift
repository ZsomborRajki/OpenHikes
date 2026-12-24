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
//  The head's range and the *Today* row read ``day``, and the *Daylight* card
//  and the sky (``WeatherSky``) read ``daylight``, so neither pair can
//  disagree.
//

import Foundation

nonisolated struct WeatherToday: Equatable, Sendable {
    let day: WeatherDaySummary
    /// Last evening's for as long as that lasts past midnight, though ``day``
    /// is the new one (``WeatherDaylight/current(in:asOf:calendar:)``).
    let daylight: WeatherDaylight
    /// Whether the reading was taken during ``day``. Only then does its
    /// temperature belong on the day's bar.
    let holdsReading: Bool

    /// `nil` when no day of `reading` is in progress as of `date`.
    ///
    /// Takes the reading and not a week, which could come without the evening
    /// whose light this may be: the sheet trims off a day that has ended.
    init?(_ reading: WeatherSnapshot, asOf date: Date, calendar: Calendar) {
        let starts = reading.days.map(\.date)
        guard let index = WeatherForecastDay.index(containing: date, startingAt: starts, calendar: calendar),
              let light = WeatherDaylight.current(in: reading.days, asOf: date, calendar: calendar) else {
            return nil
        }
        day = reading.days[index]
        daylight = light
        let takenOn = WeatherForecastDay.index(containing: reading.capturedAt, startingAt: starts, calendar: calendar)
        holdsReading = takenOn == index
    }
}
