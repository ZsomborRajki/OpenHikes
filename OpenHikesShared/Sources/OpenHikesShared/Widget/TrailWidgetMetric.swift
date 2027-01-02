//
//  TrailWidgetMetric.swift
//  OpenHikesShared
//
//  The stat chips the widget and the Live Activity draw, and the number
//  formats they share with the app. Their words and spoken phrases are in the
//  widget target's extensions, where the build extracts them into its catalog.
//

import Foundation
import Synchronization

/// One spelling for each kind of figure, on every surface. `HikeFormat` in the
/// app and the watch call these, so no two surfaces can round one figure two
/// ways.
public enum WidgetFormat {
    /// For a figure there is nothing to say about, where a zero would be a claim.
    /// A length, a height, a speed or a time left that is not a number reads as
    /// this.
    public static let missing = "—"

    /// Trail-length style, rounded as a road sign rounds: "4.2 km", "2.6 mi".
    ///
    /// `width` is `.wide` for a sentence read aloud.
    public static func length(
        meters: Double,
        locale: Locale = .current,
        width: Measurement<UnitLength>.FormatStyle.UnitWidth = .abbreviated
    ) -> String {
        guard meters.isFinite else { return missing }
        return Measurement(value: meters, unit: UnitLength.meters)
            .formatted(
                .measurement(width: width, usage: .road)
                    .locale(locale)
            )
    }

    /// A height: whole meters, or whole feet where that is the local unit, and
    /// never kilometers, which `.road` and `.general` would both make of a
    /// 1,250 m summit. No usage means "a height", so the unit is chosen by hand,
    /// by ``prefersImperialRoadUnits(in:)``, and agrees with the distance beside
    /// it in every locale.
    ///
    /// `width` is `.wide` for a sentence read aloud.
    public static func elevation(
        meters: Double,
        locale: Locale = .current,
        width: Measurement<UnitLength>.FormatStyle.UnitWidth = .abbreviated
    ) -> String {
        guard meters.isFinite else { return missing }
        let measurement = Measurement(value: meters, unit: UnitLength.meters)
        let converted = prefersImperialRoadUnits(in: locale)
            ? measurement.converted(to: .feet)
            : measurement
        return Measurement(
            value: converted.value.rounded() + 0,
            unit: converted.unit
        )
        .formatted(
            .measurement(width: width, usage: .asProvided)
                .locale(locale)
        )
    }

    /// An elapsed time as a stopwatch: "1:03:12", "12:40", for one that is spoken
    /// or paused. A clock that runs is `Text(timerInterval:)`, which the system
    /// ticks, and which has no hour field in the first hour either.
    public static func duration(seconds: TimeInterval) -> String {
        let whole = max(0, seconds.rounded())
        return Duration.seconds(whole)
            .formatted(.time(pattern: whole < secondsInHour ? .minuteSecond : .hourMinuteSecond))
    }

    private static let secondsInHour: TimeInterval = 3600

    /// ``duration(seconds:)`` in words, for VoiceOver: "1 hour, 3 minutes, 12
    /// seconds".
    public static func spokenDuration(seconds: TimeInterval, locale: Locale = .current) -> String {
        Duration.seconds(max(0, seconds.rounded())).formatted(
            Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds], width: .wide)
                .locale(locale)
        )
    }

    /// A time still to come, as a planned route writes one: "1 hr, 10 min".
    /// Rounded up to the minute and never "0 min", because a leg too short to time
    /// still takes a minute to walk. `Duration.seconds` would trap on an infinity.
    public static func timeLeft(
        seconds: TimeInterval,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated
    ) -> String {
        guard seconds.isFinite else { return missing }
        let minutes = max(1, (max(0, seconds) / 60).rounded(.up))
        return Duration.seconds(minutes * 60).formatted(
            Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: width)
        )
    }

    /// Time already spent, in a planned route's units: "2 hr, 12 min". For a
    /// figure that stands still between two writes, where the clock face of
    /// ``duration(seconds:)`` would read as one that had stopped. Rounded down: a
    /// walk is not credited with a minute it has not finished.
    public static func elapsed(
        seconds: TimeInterval,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated
    ) -> String {
        let minutes = (max(0, seconds) / 60).rounded(.down)
        return Duration.seconds(minutes * 60).formatted(
            Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: width)
        )
    }

    /// A walking speed, to one decimal: "4.3 km/h", "2.7 mph". Without
    /// `numberFormatStyle` the style rounds to whole units, and "4 km/h" cannot
    /// tell a stroll from a march.
    ///
    /// `usage: .general` with no conversion before it. Converting by the locale's
    /// measurement system disagrees with the region's road units in the eighteen
    /// locales ``prefersImperialRoadUnits(in:)`` is about.
    ///
    /// `width` is `.wide` for a sentence read aloud.
    public static func speed(
        metersPerSecond: Double,
        locale: Locale = .current,
        width: Measurement<UnitSpeed>.FormatStyle.UnitWidth = .abbreviated
    ) -> String {
        guard metersPerSecond.isFinite else { return missing }
        return Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond)
            .formatted(
                .measurement(
                    width: width,
                    usage: .general,
                    numberFormatStyle: .number.precision(.fractionLength(1))
                )
                .locale(locale)
            )
    }

    /// How much of a trail is done, as the locale writes a whole percentage:
    /// "62%", "62 %", "٦٢٪".
    ///
    /// The integer is formatted and not the fraction, so that the figure drawn is
    /// ``wholePercent(_:)``, which VoiceOver is told. Formatting the fraction
    /// rounds half to even, and 0.625 is drawn as "62%" and spoken as 63.
    public static func percent(_ fraction: Double, locale: Locale = .current) -> String {
        wholePercent(fraction).formatted(.percent.locale(locale))
    }

    /// The whole number ``percent(_:locale:)`` draws, for a sentence that speaks
    /// it and a figure drawn without a sign. A fraction that is not a number reads
    /// as none: converting it would trap, and a widget that crashes shows nothing.
    public static func wholePercent(_ fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        return Int((fraction * 100).rounded())
    }

    /// A temperature as text, for the app's badge and the widget alike.
    ///
    /// `usage: .weather`, because it asks for the unit the locale uses *for
    /// weather*. Whole degrees are pinned, because the style otherwise carries
    /// every digit through the conversion, and 12.3456 °C comes out as `54.22208°`
    /// in a capsule laid out for three characters. `WeatherReadingFormat` in the
    /// app delegates to this.
    ///
    /// Rounded before it is formatted, because the style writes -0.4 as "-0". To
    /// the even degree, as the style itself rounds.
    public static func temperature(
        _ measurement: Measurement<UnitTemperature>,
        width: Measurement<UnitTemperature>.FormatStyle.UnitWidth,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let unit = UnitTemperature(forLocale: locale, usage: .weather)
        let degrees = measurement.converted(to: unit).value.rounded(.toNearestOrEven) + 0
        return Measurement(value: degrees, unit: unit).formatted(
            .measurement(
                width: width,
                usage: .weather,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
            .locale(locale)
        )
    }

    /// The same, for the unit ``SharedWeatherReading`` is stored in.
    public static func temperature(
        celsius: Double,
        width: Measurement<UnitTemperature>.FormatStyle.UnitWidth,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        temperature(
            Measurement(value: celsius, unit: UnitTemperature.celsius),
            width: width,
            locale: locale
        )
    }

    /// Whether this region measures a road distance in miles, as
    /// ``length(meters:locale:width:)`` does by `usage: .road`, for a formatter that has
    /// no usage to pass.
    ///
    /// Not `measurementSystem`, which disagrees in eighteen of the 1,062
    /// identifiers `Locale.availableIdentifiers` has: Liberia is `ussystem` and
    /// Myanmar `uksystem`, and both sign their roads in kilometers. "5 km" would
    /// stand beside "4,101 ft" there.
    ///
    /// Foundation gives no answer, so one distance is formatted twice, by road
    /// usage and in kilometers, and the two strings compared. Looking for "mi"
    /// would fail in Scottish Gaelic, which writes `mì`, and in Lakota, which
    /// writes both units out.
    ///
    /// Kept for each ``RoadUnitsKey``, because it costs 4.9 µs against the 1.0 µs
    /// of the formatting it decides, measured over 10,000 calls.
    public static func prefersImperialRoadUnits(in locale: Locale) -> Bool {
        let key = RoadUnitsKey(locale)
        if let known = roadUnits.withLock({ $0[key] }) { return known }
        let answer = measureRoadUnits(in: locale)
        roadUnits.withLock { $0[key] = answer }
        return answer
    }

    /// The identifier alone is not enough: `Locale.current` carries the system's
    /// *Measurement System* setting beside it, and the setting can change while
    /// the process runs.
    struct RoadUnitsKey: Hashable {
        let identifier: String
        let measurementSystem: Locale.MeasurementSystem
    }

    private static let roadUnits = Mutex<[RoadUnitsKey: Bool]>([:])

    /// Five kilometers: far enough past a kilometer that no locale renders it in
    /// the smaller unit, so the unit is the only difference there can be.
    private static let roadProbeMeters: Double = 5000
    private static let roadProbe = Measurement(
        value: roadProbeMeters,
        unit: UnitLength.meters
    )

    private static func measureRoadUnits(in locale: Locale) -> Bool {
        // Whole units on both sides, so a rounding difference cannot pass for a
        // unit difference.
        let digits = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0))
            .grouping(.never)
        let road = roadProbe.formatted(
            .measurement(width: .abbreviated, usage: .road, numberFormatStyle: digits)
                .locale(locale)
        )
        let metric = roadProbe.converted(to: .kilometers).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: digits)
                .locale(locale)
        )
        return road != metric
    }
}

extension WidgetFormat.RoadUnitsKey {
    init(_ locale: Locale) {
        self.init(identifier: locale.identifier, measurementSystem: locale.measurementSystem)
    }
}

/// One labeled number the trail widget draws over its map. Formatted already,
/// because a widget is rendered to a static snapshot, and building the entry is
/// the moment the right locale is in force.
public struct TrailWidgetMetric: Sendable, Equatable, Identifiable {
    /// What the number is. The cases are in the linter's order; the builders
    /// below decide the order the chips are drawn in.
    public enum Kind: String, Sendable, CaseIterable {
        case ascent = "ascent"
        case ascentLeft = "ascentLeft"
        case averageSpeed = "averageSpeed"
        case currentElevation = "currentElevation"
        case descent = "descent"
        case distance = "distance"
        case elapsed = "elapsed"
        case highPoint = "highPoint"
        case length = "length"
        case lowPoint = "lowPoint"
        case points = "points"
        case remaining = "remaining"
        case timeLeft = "timeLeft"
    }

    public let kind: Kind
    public let value: String
    /// ``value`` as VoiceOver is given it, with its unit in words.
    public let spokenValue: String

    /// - Parameter spokenValue: left out for a figure with no unit to say.
    public init(kind: Kind, value: String, spokenValue: String? = nil) {
        self.kind = kind
        self.value = value
        self.spokenValue = spokenValue ?? value
    }

    /// A distance, drawn short and spoken in words.
    public init(kind: Kind, lengthMeters meters: Double, locale: Locale) {
        self.init(
            kind: kind,
            value: WidgetFormat.length(meters: meters, locale: locale),
            spokenValue: WidgetFormat.length(meters: meters, locale: locale, width: .wide)
        )
    }

    /// A height, drawn short and spoken in words.
    init(kind: Kind, heightMeters meters: Double, locale: Locale) {
        self.init(
            kind: kind,
            value: WidgetFormat.elevation(meters: meters, locale: locale),
            spokenValue: WidgetFormat.elevation(meters: meters, locale: locale, width: .wide)
        )
    }

    public var id: String { kind.rawValue }

    /// The SF Symbol drawn beside ``value``. Decoration: the widget is one
    /// accessibility element, and speaks the label instead.
    public var symbolName: String {
        switch kind {
        case .ascent, .ascentLeft: "arrow.up.forward"
        case .averageSpeed: "speedometer"
        case .currentElevation: "figure.hiking"
        case .descent: "arrow.down.forward"
        case .distance: "figure.walk"
        case .elapsed: "stopwatch"
        case .highPoint: "arrow.up.to.line"
        case .length: "point.topleft.down.to.point.bottomright.curvepath"
        case .lowPoint: "arrow.down.to.line"
        case .points: "point.3.connected.trianglepath.dotted"
        case .remaining: "flag.pattern.checkered"
        case .timeLeft: "clock"
        }
    }

}

/// The one place each chip is built. `nil` for a figure there is nothing to say
/// about, which ``band(_:limit:)`` leaves out.
extension TrailWidgetMetric {
    /// Absent for a route with no elevations, and for a flat one.
    public static func ascent(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(kind: .ascent, heightMeters: meters, locale: locale)
    }

    /// The whole route, end to end. Absent for a zero length, which is a trail
    /// that failed to import.
    static func length(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(kind: .length, lengthMeters: meters, locale: locale)
    }

    /// How far a recording has come. Formatted as ``length(meters:locale:)`` is,
    /// and a kind of its own because VoiceOver says "Hiked" and not "Length".
    /// Absent before the walk has moved.
    public static func distance(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(kind: .distance, lengthMeters: meters, locale: locale)
    }

    /// Sea level is a real height, so this is absent only with no live fix.
    public static func currentElevation(meters: Double?, locale: Locale) -> Self? {
        guard let meters else { return nil }
        return Self(kind: .currentElevation, heightMeters: meters, locale: locale)
    }

    /// Absent where ``SharedTrailSnapshot/Walk/secondsLeft`` is, and once the
    /// trail is done.
    public static func timeLeft(seconds: TimeInterval?) -> Self? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return Self(
            kind: .timeLeft,
            value: WidgetFormat.timeLeft(seconds: seconds),
            spokenValue: WidgetFormat.timeLeft(seconds: seconds, width: .wide)
        )
    }

    /// Absent until the walk has covered ground.
    public static func averageSpeed(metersPerSecond: Double?, locale: Locale) -> Self? {
        guard let metersPerSecond, metersPerSecond > 0 else { return nil }
        return Self(
            kind: .averageSpeed,
            value: WidgetFormat.speed(metersPerSecond: metersPerSecond, locale: locale),
            spokenValue: WidgetFormat.speed(metersPerSecond: metersPerSecond, locale: locale, width: .wide)
        )
    }

    /// Absent before the first fix, when "0 pts" would read as a recording that
    /// is broken.
    public static func points(_ count: Int?, locale: Locale) -> Self? {
        guard let count, count > 0 else { return nil }
        return Self(
            kind: .points,
            value: count.formatted(.number.locale(locale))
        )
    }
}

public extension TrailWidgetMetric {
    /// The chips a snapshot offers, cut to what the family has room for.
    ///
    /// A chip that is `nil` is left out, never drawn as a dash, and the cut comes
    /// after that, so a missing first chip promotes the second.
    ///
    /// - Parameter candidates: Most useful first.
    static func band(_ candidates: [TrailWidgetMetric?], limit: Int) -> [TrailWidgetMetric] {
        guard limit > 0 else { return [] }
        return Array(candidates.compactMap(\.self).prefix(limit))
    }

}

public extension SharedTrailSnapshot {
    /// The stat chips for this trail, most useful first.
    ///
    /// One fact about height, the climb, because the map cannot draw it: on a loop
    /// the descent is the same number, and a summit's height is for the app. Then
    /// the length, because how hard a trail is comes before how far. The hiker's
    /// own height is last, and the one a narrow family gives up, because the
    /// ribbon or the bar already says how far along they are.
    func metrics(limit: Int, locale: Locale = .current) -> [TrailWidgetMetric] {
        TrailWidgetMetric.band(
            [
                TrailWidgetMetric.ascent(
                    meters: elevationGainMeters,
                    locale: locale
                ),
                TrailWidgetMetric.length(
                    meters: totalDistanceMeters,
                    locale: locale
                ),
                TrailWidgetMetric.currentElevation(
                    meters: liveFix?.elevationMeters,
                    locale: locale
                ),
            ],
            limit: limit
        )
    }

}

public extension SharedRecordingSnapshot {
    /// The stat chips for a recording in progress, most useful first.
    ///
    /// The climb comes before the distance, as in the trail's band, so that the
    /// two do not swap places when a hiker starts recording along the trail they
    /// were following. The average speed is the one a narrow family gives up.
    func metrics(limit: Int, locale: Locale = .current) -> [TrailWidgetMetric] {
        TrailWidgetMetric.band(
            [
                TrailWidgetMetric.ascent(
                    meters: elevationGainMeters,
                    locale: locale
                ),
                TrailWidgetMetric.distance(
                    meters: distanceMeters,
                    locale: locale
                ),
                TrailWidgetMetric.averageSpeed(
                    metersPerSecond: averageSpeedMetersPerSecond,
                    locale: locale
                ),
            ],
            limit: limit
        )
    }

}
