//
//  WeatherHourSummary.swift
//  OpenHikes
//
//  One hour of the forecast.
//

import Foundation

/// What one hour of the forecast says, in the units the provider used.
nonisolated struct WeatherHourSummary: Codable, Equatable, Sendable, Identifiable {
    /// The hour's start.
    let date: Date
    let symbolName: String
    let temperature: Measurement<UnitTemperature>
    /// The chance of precipitation in this hour, 0...1. Kept when it is zero:
    /// whether to draw it is the sheet's to decide.
    let precipitationChance: Double

    var id: Date { date }
}

nonisolated enum WeatherHourlyPolicy {
    /// Twelve hours, which is a walk with some to spare. It bounds what is
    /// stored with every reading too.
    static let horizon = 12

    /// Not a `TimeInterval` extension, which would be main-actor isolated by
    /// default and out of reach of ``WeatherHourSummary/upcoming(in:asOf:)``.
    static let hourSeconds: TimeInterval = 3600
}

extension WeatherHourSummary {
    /// The hours of `strip` that have not ended as of `date`, the hour in
    /// progress first. Applied to a reading as it is fetched and again as it
    /// is drawn (``WeatherToday``).
    nonisolated static func upcoming(in strip: [Self], asOf date: Date) -> [Self] {
        strip.filter { $0.date.addingTimeInterval(WeatherHourlyPolicy.hourSeconds) > date }
    }

    /// Whether this is the hour in progress as of `date`, which the strip
    /// names *Now*. Asked only of an hour ``upcoming(in:asOf:)`` kept, or an
    /// hour that has ended would be one too.
    nonisolated func isInProgress(asOf date: Date) -> Bool {
        self.date <= date
    }
}

#if DEBUG
extension WeatherHourSummary {
    /// A strip for previews and the `--ui-test-weather` fixture. Computed,
    /// because a stored one would describe the past in a long simulator
    /// session.
    ///
    /// Each hour differs from its neighbours and only one is wet, so a column
    /// wired to the wrong value shows it.
    static var previewStrip: [Self] {
        let start = Date.now
        return (0..<Preview.hours).map { offset in
            Self(
                date: start.addingTimeInterval(Double(offset) * WeatherHourlyPolicy.hourSeconds),
                symbolName: offset == Preview.wetHour ? "cloud.rain.fill" : "cloud.sun.fill",
                temperature: Measurement(
                    value: Preview.celsius(atHour: offset),
                    unit: UnitTemperature.celsius
                ),
                precipitationChance: offset == Preview.wetHour ? Preview.wetChance : 0
            )
        }
    }

    private enum Preview {
        static let hours = 12
        /// Not the first column, where a mis-indexed strip would put it.
        static let wetHour = 4
        static let wetChance = 0.6
        static let peakCelsius: Double = 16
        static let swingCelsius: Double = 4

        /// A day that warms to ``peakCelsius`` and cools again, so no two
        /// adjacent columns read the same.
        static func celsius(atHour offset: Int) -> Double {
            peakCelsius - abs(Double(offset - wetHour)) * swingCelsius / Double(wetHour)
        }
    }
}
#endif
