//
//  HikeFormat.swift
//  OpenHikesData
//
//  Formatting helpers for hike stats (duration, elevation, speed).
//

import Foundation
import OpenHikesShared

nonisolated public enum HikeFormat {
    /// "1h 25m", or "25m 10s" under an hour. `.narrow`, because `.abbreviated`
    /// is "1 hr, 25 min", more than a stat tile has room for.
    public static func duration(_ interval: TimeInterval) -> String {
        units(interval, width: .narrow)
    }

    /// ``duration(_:)`` in words, for VoiceOver and Siri.
    public static func spokenDuration(_ interval: TimeInterval) -> String {
        units(interval, width: .wide)
    }

    /// The units are picked on the interval as it will be rounded, so the last
    /// half second of an hour reads as the hour and never as "60m".
    private static func units(_ interval: TimeInterval, width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        guard interval.isFinite else { return "—" }
        let units: Set<Duration.UnitsFormatStyle.Unit> = interval.rounded() >= 3600
            ? [.hours, .minutes]
            : [.minutes, .seconds]
        return Duration.seconds(interval).formatted(.units(allowed: units, width: width))
    }

    /// How long a planned route takes, as Apple Maps writes it on a route ("1
    /// hr, 5 min"): rounded up to the minute, and never "0 min".
    public static func travelTime(_ interval: TimeInterval) -> String {
        guard interval.isFinite else { return "—" }
        return WidgetFormat.timeLeft(seconds: interval)
    }

    public static func spokenTravelTime(_ interval: TimeInterval) -> String {
        guard interval.isFinite else { return "—" }
        return WidgetFormat.timeLeft(seconds: interval, width: .wide)
    }

    /// The date and the time to the minute.
    ///
    /// `static let` because these are drawn per cell. `Date.FormatStyle`
    /// defaults to `Locale.autoupdatingCurrent`, so a static one still follows
    /// a change of language or region.
    private static let timestampStyle = Date.FormatStyle(date: .abbreviated, time: .shortened)
    /// The time alone, for a caption already sitting under a known date.
    private static let timeOfDayStyle = Date.FormatStyle(date: .omitted, time: .shortened)

    public static func timestamp(_ date: Date) -> String {
        date.formatted(timestampStyle)
    }

    public static func timeOfDay(_ date: Date) -> String {
        date.formatted(timeOfDayStyle)
    }

    /// A height in whole metres, or whole feet where that is the local unit,
    /// never promoted to kilometres. A dash for a figure that is not a number,
    /// as every figure here gets. For a distance use ``length(_:locale:)``.
    ///
    /// The unit follows `locale`, a parameter here and below so that a suite
    /// can name the region it asks about.
    public static func elevation(
        _ meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard meters.isFinite else { return "—" }
        return WidgetFormat.elevation(meters: meters, locale: locale)
    }

    /// The same height in words, for a sentence that is read aloud.
    public static func spokenElevation(
        _ meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard meters.isFinite else { return "—" }
        return WidgetFormat.elevation(meters: meters, locale: locale, width: .wide)
    }

    /// How far something is, rounded as a road sign rounds: "850 m", "4.2 km",
    /// "2.6 mi".
    public static func length(
        _ meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard meters.isFinite else { return "—" }
        return WidgetFormat.length(meters: meters, locale: locale)
    }

    /// The same distance in words, for a sentence that is read aloud.
    public static func spokenLength(
        _ meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard meters.isFinite else { return "—" }
        return WidgetFormat.length(meters: meters, locale: locale, width: .wide)
    }

    /// One decimal, in the unit the reader's region measures speed in.
    public static func speed(
        _ metersPerSecond: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard metersPerSecond.isFinite else { return "—" }
        return WidgetFormat.speed(metersPerSecond: metersPerSecond, locale: locale)
    }
}
