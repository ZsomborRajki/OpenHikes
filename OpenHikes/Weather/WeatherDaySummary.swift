//
//  WeatherDaySummary.swift
//  OpenHikes
//
//  One day of the forecast.
//
//  A day has its own sunrise, sunset and dusk, because a reading outlives the
//  day it was taken on and the sheet draws the day in progress
//  (``WeatherToday``). The rows do not show them: in the far north a day can
//  have none, and a gap in one row would read as missing data.
//

import Foundation

/// What one day of the forecast says, in the units the provider used.
nonisolated struct WeatherDaySummary: Codable, Equatable, Sendable, Identifiable {
    /// The day's start, at midnight in the forecast's zone.
    let date: Date
    let symbolName: String
    let highTemperature: Measurement<UnitTemperature>
    let lowTemperature: Measurement<UnitTemperature>
    /// The chance of precipitation across the day, 0...1. Kept when it is
    /// zero: whether to draw it is the sheet's to decide.
    let precipitationChance: Double
    /// One value rather than three optional dates here, so that a stored day
    /// that says nothing of its sun is refused, not restored as a day under
    /// the midnight sun.
    let daylight: WeatherDaylight

    /// The sun defaults to none, for a suite or a fixture that is not about
    /// the light. The mapping always says.
    init(
        date: Date,
        symbolName: String,
        highTemperature: Measurement<UnitTemperature>,
        lowTemperature: Measurement<UnitTemperature>,
        precipitationChance: Double,
        sunrise: Date? = nil,
        sunset: Date? = nil,
        civilDusk: Date? = nil
    ) {
        self.date = date
        self.symbolName = symbolName
        self.highTemperature = highTemperature
        self.lowTemperature = lowTemperature
        self.precipitationChance = precipitationChance
        daylight = WeatherDaylight(sunrise: sunrise, sunset: sunset, civilDusk: civilDusk)
    }

    var id: Date { date }
}

extension WeatherDaySummary {
    /// The days of `week` that have not ended as of `date`, the day in
    /// progress first.
    ///
    /// Applied to a reading as it is fetched (``kept(of:asOf:calendar:)``) and
    /// again as it is drawn (``WeatherToday``).
    ///
    /// A day is kept until it ends (``WeatherForecastDay``), never compared by
    /// calendar day: read from California, Tokyo's today can begin yesterday,
    /// and its row would be dropped. `calendar` decides only when the last day
    /// ends.
    nonisolated static func upcoming(
        in week: [Self],
        asOf date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Self] {
        let starts = week.map(\.date)
        return week.indices
            .filter { index in
                guard let end = WeatherForecastDay.end(ofDayAt: index, startingAt: starts, calendar: calendar) else {
                    // A calendar that cannot add a day is no reason to hide
                    // the forecast.
                    return true
                }
                return end > date
            }
            .map { week[$0] }
    }

    /// The days a reading fetched at `date` keeps: a week from the day in
    /// progress on, and the day before it only while its light lasts, for
    /// ``WeatherDaylight/current(in:asOf:calendar:)`` to find.
    nonisolated static func kept(
        of forecast: [Self],
        asOf date: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Self] {
        let upcoming = upcoming(in: forecast, asOf: date, calendar: calendar)
        let week = Array(upcoming.prefix(WeatherDailyPolicy.horizon))
        guard let lastEvening = forecast.dropLast(upcoming.count).last,
              !lastEvening.daylight.isOver(asOf: date) else { return week }
        return [lastEvening] + week
    }
}

/// Which forecast day an instant falls in.
///
/// A day runs from its start to the next day's start. A start is midnight in
/// the forecast's zone, which WeatherKit does not say, so asking the reader's
/// calendar which day it falls on gives the wrong day abroad. The span between
/// two starts needs no zone, and is right on a night the clocks change.
///
/// Only the last day, with no next start, asks a `Calendar`.
nonisolated enum WeatherForecastDay {
    /// The reader's calendar in a forecast's own zone, to ask when its last
    /// day ends.
    static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = timeZone
        return calendar
    }

    /// When the day starting at `starts[index]` ends, or `nil` when `calendar`
    /// cannot say. `starts` is in order.
    static func end(ofDayAt index: Int, startingAt starts: [Date], calendar: Calendar) -> Date? {
        let next = starts.index(after: index)
        return next < starts.endIndex
            ? starts[next]
            : calendar.date(byAdding: .day, value: 1, to: starts[index])
    }

    /// The index of the day `date` falls in, or `nil` when it is before the
    /// first day or after the last.
    static func index(containing date: Date, startingAt starts: [Date], calendar: Calendar) -> Int? {
        guard let index = starts.lastIndex(where: { $0 <= date }) else { return nil }
        // As in ``WeatherDaySummary/upcoming(in:asOf:calendar:)``, a last day
        // whose end is not known is kept.
        guard let end = end(ofDayAt: index, startingAt: starts, calendar: calendar) else { return index }
        return date < end ? index : nil
    }
}

nonisolated enum WeatherDailyPolicy {
    /// Seven days, and not the ten WeatherKit has: the strip is for choosing
    /// a day this week, and seven always reach the next weekend. It bounds
    /// what is stored with every reading too, to which last evening's day can
    /// add one (``WeatherDaySummary/kept(of:asOf:calendar:)``).
    static let horizon = 7

    private static let daySeconds: TimeInterval = 86_400

    /// The time to ask WeatherKit's days for at `now`. It answers with each day
    /// whose midnight, at the place, falls in it, and with ten at the most.
    ///
    /// Told in hours, because the place's zone is not known: in any zone, and
    /// over a change of the clocks, this holds the midnights of today and the
    /// six days after it, that of yesterday while its light can last, and
    /// never more than ten.
    static func spanToAsk(at now: Date) -> Range<Date> {
        now.addingTimeInterval(-2 * daySeconds)..<now.addingTimeInterval(Double(horizon) * daySeconds)
    }
}

#if DEBUG
extension WeatherDaySummary {
    /// A week for previews and the `--ui-test-weather` fixture. Computed,
    /// because a stored one would begin yesterday in a long simulator session.
    ///
    /// Each day differs from its neighbours and only one is wet, so a row
    /// wired to the wrong value shows it. The first day's sun is
    /// ``WeatherDaylight/uiTestFixture``.
    static var previewWeek: [Self] {
        let start = Date.now
        let light = WeatherDaylight.uiTestFixture
        return (0..<WeatherDailyPolicy.horizon).map { offset in
            let later = Double(offset) * Preview.daySeconds
            return Self(
                date: start.addingTimeInterval(later),
                symbolName: offset == Preview.wetDay ? "cloud.rain.fill" : "cloud.sun.fill",
                highTemperature: Measurement(
                    value: Preview.highCelsius(onDay: offset),
                    unit: UnitTemperature.celsius
                ),
                lowTemperature: Measurement(
                    value: Preview.highCelsius(onDay: offset) - Preview.swingCelsius,
                    unit: UnitTemperature.celsius
                ),
                precipitationChance: offset == Preview.wetDay ? Preview.wetChance : 0,
                sunrise: light.sunrise?.addingTimeInterval(later),
                sunset: light.sunset?.addingTimeInterval(later),
                civilDusk: light.civilDusk?.addingTimeInterval(later)
            )
        }
    }

    private enum Preview {
        static let daySeconds: TimeInterval = 86_400
        /// Not the first row, where a mis-indexed strip would put it.
        static let wetDay = 2
        static let wetChance = 0.7
        static let peakCelsius: Double = 18
        static let swingCelsius: Double = 6

        /// A week that warms and cools again, so no two adjacent rows read the
        /// same.
        static func highCelsius(onDay offset: Int) -> Double {
            peakCelsius - abs(Double(offset - wetDay)) * swingCelsius / Double(wetDay)
        }
    }
}
#endif
