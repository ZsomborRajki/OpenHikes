//
//  HikeFormat.swift
//  OpenHikes
//
//  Formatting helpers for hike stats (duration, elevation, speed).
//

import Foundation
import OpenHikesShared

nonisolated public enum HikeFormat {
    /// "1h 25m", or "25m 10s" under an hour, where the seconds are what is of
    /// interest.
    ///
    /// `.narrow`, because `Duration`'s `.abbreviated` is "1 hr, 25 min", more
    /// than a stat tile has room for.
    public static func duration(_ interval: TimeInterval) -> String {
        units(interval, width: .narrow)
    }

    /// ``duration(_:)`` in words, for VoiceOver and Siri: a speech synthesizer
    /// handed "1h 25m" has to guess.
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

    /// How long a planned route takes, as Apple Maps writes it on a route —
    /// "1 hr, 5 min" — rounded up to the minute, and never "0 min".
    ///
    /// ``WidgetFormat/timeLeft(seconds:width:)``, which the widget and the
    /// Live Activity draw time left with: one rule for a time still to come,
    /// wherever it is shown.
    public static func travelTime(_ interval: TimeInterval) -> String {
        guard interval.isFinite else { return "—" }
        return WidgetFormat.timeLeft(seconds: interval)
    }

    public static func spokenTravelTime(_ interval: TimeInterval) -> String {
        guard interval.isFinite else { return "—" }
        return WidgetFormat.timeLeft(seconds: interval, width: .wide)
    }

    /// The date and the time to the minute — what a photograph, a map pin and
    /// the sync status all put beside themselves.
    ///
    /// `static let` because these are attached per cell. A `Date.FormatStyle`
    /// written at the call site is a fresh value each time, so a grid of a
    /// dozen photographs built a dozen of them on every pass, and the pass ran
    /// on every tick of a checkbox.
    ///
    /// Safe to hold: `Date.FormatStyle` defaults to `Locale.autoupdatingCurrent`,
    /// so a static one still follows a change of language or region.
    private static let timestampStyle = Date.FormatStyle(date: .abbreviated, time: .shortened)
    /// The time alone, for a caption already sitting under a known date.
    private static let timeOfDayStyle = Date.FormatStyle(date: .omitted, time: .shortened)

    public static func timestamp(_ date: Date) -> String {
        date.formatted(timestampStyle)
    }

    public static func timeOfDay(_ date: Date) -> String {
        date.formatted(timeOfDayStyle)
    }

    /// A height: whole metres, or whole feet where that is the local unit,
    /// and never promoted to kilometres — a 1,250 m summit is 1,250 m high,
    /// not "1.2 km" high, which is what `.road` and `.general` would both
    /// make of it.
    ///
    /// This was `length(_:)`, and it formatted `usage: .asProvided` on a
    /// measurement built in metres, so it rendered metres to every reader in
    /// the world while the distance beside it used `usage: .road` and adapted.
    /// A US reader read "3.1 mi" and "1,250 m" in the same stats card — and
    /// the widget's formatter had already been given the conversion, so the
    /// app and the widget disagreed about the same hike. That is the same bug
    /// ``speed(_:locale:)`` and `WeatherReadingFormat` were each fixed for;
    /// elevation is the row that was never given the treatment. It is that
    /// formatter now, ``WidgetFormat/elevation(meters:locale:width:)``, rather
    /// than a second copy of its conversion — which is what the eighteen
    /// locales ``WidgetFormat/prefersImperialRoadUnits(in:)`` names needed:
    /// `en_LR` drew "5 km" and "4,101 ft" in one stat grid while the copy
    /// here still asked `measurementSystem`.
    ///
    /// Renamed at the same time, because the old name is what let *Inferred
    /// Path* — a distance — be formatted by the elevation formatter without
    /// anyone noticing. A distance uses `usage: .road` directly, the way the
    /// *Distance* row it sits beneath always has.
    ///
    /// A dash for a figure that isn't a number, the same answer
    /// ``duration(_:)`` gives and for the same reason: an elevation total
    /// derived from a route carrying a non-finite height formats as "∞ m" or
    /// "NaN m", and both read on a stat tile as though something had been
    /// measured.
    ///
    /// The `locale` parameter is a test seam, as it is on ``speed(_:locale:)``
    /// and for the same reason: region is the input this is sensitive to, and
    /// a suite that could only ask about the simulator's own region would
    /// assert whatever the machine happened to be set to — which is exactly
    /// how a formatting bug survives a green test run.
    public static func elevation(
        _ meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard meters.isFinite else { return "—" }
        return WidgetFormat.elevation(meters: meters, locale: locale)
    }

    /// The same height, in words, for a sentence that is read aloud.
    ///
    /// ``spokenDuration(_:)``'s counterpart, and there for the same reason: a
    /// speech synthesiser handed "535 m" is being asked to guess. The unit is
    /// chosen the same way, so a US reader hears "1,755 feet" where the chart
    /// draws "1,755 ft" — rather than the "535 meters at 0.4 miles" this used
    /// to say.
    public static func spokenElevation(
        _ meters: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard meters.isFinite else { return "—" }
        return WidgetFormat.elevation(meters: meters, locale: locale, width: .wide)
    }

    /// One decimal, in whatever unit the reader's region measures speed in.
    ///
    /// `usage: .general` rather than `.asProvided`, and no explicit conversion
    /// before it: `.asProvided` renders the unit it was handed, so pinning the
    /// value to km/h first pinned the *whole app* to km/h. The distance beside
    /// it has always used `usage: .road` and does adapt, which left a reader in
    /// the US looking at "3.1 mi" and "5.0 km/h" in the same grid. `.general`
    /// gives mph for `en_US` and `en_GB` and km/h for `de_DE` and `ja_JP`, from
    /// the same metres-per-second input, so the two rows finally agree.
    ///
    /// `numberFormatStyle` is kept because the unit change must not quietly
    /// become a precision change as well: without it the style rounds to whole
    /// units, and "4 km/h" cannot tell a stroll from a march.
    ///
    /// The `locale` parameter is a test seam. Region is exactly the input this
    /// is now sensitive to, and a suite that could only ask about the
    /// simulator's own region would assert whatever the machine happened to be
    /// set to — which is how a formatting bug survives a green test run.
    public static func speed(
        _ metersPerSecond: Double,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        guard metersPerSecond.isFinite else { return "—" }
        return WidgetFormat.speed(metersPerSecond: metersPerSecond, locale: locale)
    }
}
