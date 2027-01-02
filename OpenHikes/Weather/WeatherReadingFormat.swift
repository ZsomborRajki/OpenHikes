//
//  WeatherReadingFormat.swift
//  OpenHikes
//
//  How a reading is put into words, and when it stops counting as one.
//
//  Every measurement goes through a formatter here, and is never drawn from
//  its `value`, which is in the provider's unit: 12 °C drawn as a bare `12°` is
//  read as Fahrenheit in the US. What is drawn and what VoiceOver speaks differ only
//  in how wide the unit is spelled.
//

import Foundation
import OpenHikesShared

nonisolated enum WeatherReadingFormat {
    private static let secondsPerMinute: Double = 60

    /// How much walking light is left, in hours and minutes, without a zero
    /// field.
    ///
    /// Rounded down to the minute, so that it never promises light that is not
    /// there. The rounding is done before formatting, because `.units` rounds
    /// the smallest field it shows: 2,370 seconds come out as "40 min".
    static func remainingLight(
        _ seconds: TimeInterval,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let whole = max(0, seconds)
        let flooredToMinute = (whole / secondsPerMinute).rounded(.down) * secondsPerMinute
        return Duration.seconds(flooredToMinute).formatted(
            .units(
                allowed: [.hours, .minutes],
                width: .abbreviated,
                zeroValueUnits: .hide
            )
            .locale(locale)
        )
    }

    /// A temperature, by the formatter the widget uses too, so that the app
    /// and the home screen cannot round one reading two ways.
    static func temperature(
        _ measurement: Measurement<UnitTemperature>,
        width: Measurement<UnitTemperature>.FormatStyle.UnitWidth,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        WidgetFormat.temperature(measurement, width: width, locale: locale)
    }

    /// A day's high and low as a sentence, for VoiceOver.
    static func spokenRange(of day: WeatherDaySummary) -> String {
        let highest = temperature(day.highTemperature, width: .wide)
        let lowest = temperature(day.lowTemperature, width: .wide)
        return String(localized: "High \(highest), low \(lowest)", comment: "A day's forecast range, spoken")
    }

    /// A fraction of one, as a whole percentage.
    static func percentage(
        _ fraction: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        fraction.formatted(
            .percent.precision(.fractionLength(0)).locale(locale)
        )
    }

    /// A wind speed in whole units, in the one the reader's region uses.
    static func windSpeed(
        _ measurement: Measurement<UnitSpeed>,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard measurement.value.isFinite else { return "\u{2014}" }
        return measurement.formatted(windSpeedStyle(in: locale))
    }

    /// `usage: .general` for the region's own unit: `.asProvided` would keep
    /// the provider's.
    private static func windSpeedStyle(in locale: Locale) -> Measurement<UnitSpeed>.FormatStyle {
        .measurement(
            width: .abbreviated,
            usage: .general,
            numberFormatStyle: .number.precision(.fractionLength(0))
        )
        .locale(locale)
    }

    /// Which way the wind comes from, as one of sixteen compass points. Eight
    /// would put too wide an error on a reading, and few readers can place
    /// thirty-two.
    static func windDirection(_ measurement: Measurement<UnitAngle>) -> String? {
        let degrees = measurement.converted(to: .degrees).value
        guard degrees.isFinite else { return nil }
        let sector = Int((degrees / Self.compassSectorDegrees).rounded())
        let points = Self.compassPoints
        return points[((sector % points.count) + points.count) % points.count]
    }

    private static let compassSectorDegrees = 22.5

    /// Speed, direction, and the gust when there is one, for the wind card to
    /// be read aloud as one sentence.
    static func wind(_ wind: WeatherWind) -> String {
        let speed = windSpeed(wind.speed)
        let described = windDirection(wind.direction).map { direction in
            String(localized: "\(speed) \(direction)", comment: "A wind speed and its compass direction")
        } ?? speed
        guard let gust = wind.gust else { return described }
        return String(
            localized: "\(described), gusting \(windSpeed(gust))",
            comment: "A wind speed and direction, followed by the gust speed"
        )
    }

    /// A wind speed as its figure and its unit, for the compass to set apart.
    /// Taken apart by the formatter's own runs and never at a space: which
    /// side the unit is on, and what stands between, is the locale's.
    static func windSpeedParts(
        _ measurement: Measurement<UnitSpeed>,
        locale: Locale = .autoupdatingCurrent
    ) -> (figure: String, unit: String) {
        guard measurement.value.isFinite else { return ("\u{2014}", "") }
        let formatted = measurement.formatted(windSpeedStyle(in: locale).attributed)
        var figure = ""
        var unit = ""
        for run in formatted.runs {
            let text = String(formatted[run.range].characters)
            switch run.measurement {
            case .value: figure += text
            case .unit: unit += text
            default: break
            }
        }
        return figure.isEmpty ? (String(formatted.characters), "") : (figure, unit)
    }

    /// The bearing the wind comes from beside its compass point: "315° NW".
    /// `nil` where the bearing is not a number.
    static func windBearing(
        _ measurement: Measurement<UnitAngle>,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        guard let point = windDirection(measurement) else { return nil }
        let degrees = measurement.converted(to: .degrees).formatted(
            .measurement(
                width: .narrow,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
            .locale(locale)
        )
        return "\(degrees) \(point)"
    }

    /// Below this a chance of rain is not drawn or spoken, so that the wet
    /// hour stands out among the dry ones.
    static let precipitationChanceFloor = 0.05

    /// The chance of rain as the forecasts draw and speak it, or `nil` below
    /// ``precipitationChanceFloor``.
    static func precipitationChance(
        _ chance: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        chance >= precipitationChanceFloor ? percentage(chance, locale: locale) : nil
    }

    /// North first, clockwise. Each is a string of its own, because another
    /// language's points are not made from ours letter by letter.
    private static let compassPoints: [String] = [
        String(localized: "N"),
        String(localized: "NNE"),
        String(localized: "NE"),
        String(localized: "ENE"),
        String(localized: "E"),
        String(localized: "ESE"),
        String(localized: "SE"),
        String(localized: "SSE"),
        String(localized: "S"),
        String(localized: "SSW"),
        String(localized: "SW"),
        String(localized: "WSW"),
        String(localized: "W"),
        String(localized: "WNW"),
        String(localized: "NW"),
        String(localized: "NNW"),
    ]

    /// Barometric pressure, in the reader's own unit. Up to two decimals,
    /// because inches of mercury are read to them: 29.92 is the figure, not
    /// 30.
    static func pressure(
        _ measurement: Measurement<UnitPressure>,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard measurement.value.isFinite else { return "\u{2014}" }
        return measurement.formatted(
            .measurement(
                width: .abbreviated,
                usage: .barometric,
                numberFormatStyle: .number.precision(.fractionLength(0...2))
            )
            .locale(locale)
        )
    }

    /// How far it can be seen, in the unit the region's road signs use.
    static func visibility(
        _ measurement: Measurement<UnitLength>,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard measurement.value.isFinite else { return "\u{2014}" }
        return measurement.formatted(
            .measurement(width: .abbreviated, usage: .road)
                .locale(locale)
        )
    }

    /// Rain or snow as a depth per hour. Foundation formats quantities and not
    /// rates, so the hour is spelled beside it. Inches take a second decimal,
    /// because light rain is a few hundredths of one.
    static func precipitation(
        _ measurement: Measurement<UnitLength>,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard measurement.value.isFinite else { return "\u{2014}" }
        let decimals = UnitLength(forLocale: locale, usage: .rainfall) == .inches ? 2 : 1
        let depth = measurement.formatted(
            .measurement(
                width: .abbreviated,
                usage: .rainfall,
                numberFormatStyle: .number.precision(.fractionLength(0...decimals))
            )
            .locale(locale)
        )
        return String(localized: "\(depth)/h", comment: "A depth of rain per hour")
    }

    /// The ultraviolet index and its band: the number means little without the
    /// scale, and the band cannot be compared.
    static func uvIndex(_ index: WeatherUVIndex) -> String {
        String(
            localized: "\(index.value) \(index.category.label)",
            comment: "A UV index number followed by its exposure band"
        )
    }

    /// How old a reading is, in two units at most. Seconds are allowed because
    /// a reading taken just now would otherwise be "0 minutes" old.
    static func age(
        _ interval: TimeInterval,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        Duration.seconds(max(0, interval)).formatted(
            .units(
                allowed: [.days, .hours, .minutes, .seconds],
                width: .wide,
                maximumUnitCount: 2
            )
            .locale(locale)
        )
    }
}

nonisolated extension WeatherPollingPolicy {
    /// How old a reading may get before it stops being shown as the current
    /// conditions.
    ///
    /// Two freshness intervals. After one it is only due for a refresh, which
    /// is ordinary. By two, a scheduled refresh and every quick retry of
    /// `retryDelays` have failed.
    ///
    /// Not WeatherKit's `expirationDate`, which says when the provider will
    /// have new data, about an hour on, and not when this app last reached it.
    var stalenessInterval: TimeInterval { freshnessInterval * 2 }
}

extension WeatherSnapshot {
    /// What the badge draws, in the locale's shortest spelling: `54°` where
    /// the unit is unambiguous and `12 °C` where it is not.
    func formattedTemperature(locale: Locale = .autoupdatingCurrent) -> String {
        WeatherReadingFormat.temperature(temperature, width: .narrow, locale: locale)
    }

    /// What VoiceOver speaks: the same rounded quantity, its unit spelled out.
    func spokenTemperature(locale: Locale = .autoupdatingCurrent) -> String {
        WeatherReadingFormat.temperature(temperature, width: .wide, locale: locale)
    }

    /// How long ago this reading was taken. Never negative, though the
    /// provider's clock can be ahead of the device's.
    func age(asOf now: Date = .now) -> TimeInterval {
        max(0, now.timeIntervalSince(capturedAt))
    }

    func formattedAge(
        asOf now: Date = .now,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        WeatherReadingFormat.age(age(asOf: now), locale: locale)
    }

    /// When this reading was taken, for a surface that nothing redraws as it
    /// ages. With the date, because a reading is kept until the next one
    /// lands, and a weekday would fit last week's too.
    func formattedCaptureTime(
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        capturedAt.formatted(
            Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.wide).hour().minute()
        )
    }

    /// When this reading stops counting as the current conditions, and the
    /// badge dims.
    func stalenessDate(policy: WeatherPollingPolicy = .standard) -> Date {
        capturedAt.addingTimeInterval(policy.stalenessInterval)
    }

    func isStale(
        asOf now: Date = .now,
        policy: WeatherPollingPolicy = .standard
    ) -> Bool {
        age(asOf: now) >= policy.stalenessInterval
    }
}
