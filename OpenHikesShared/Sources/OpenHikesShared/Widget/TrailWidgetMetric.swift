//
//  TrailWidgetMetric.swift
//  OpenHikesShared
//
//  The small stat chips the iOS widget stacks down its top-right corner, and
//  the number formatting they share with everything else it says.
//
//  The package chooses the figures and formats them once for every surface.
//  Their words and spoken phrases live in the widget target’s extensions,
//  where the build extracts them into its String Catalog.
//

import Foundation
import Synchronization

/// Number formatting shared by everything the widget draws, so a distance in
/// the status line cannot be rounded differently from a distance in a chip.
///
/// `public` because the app is now held to it as well: `HikeFormat.elevation`
/// has to give the same answer ``elevation(meters:locale:width:)`` does, and
/// `ElevationFormatTests` asserts that against this type rather than against a
/// restatement of the formula, which would only agree with itself. The app and
/// the widget drew the same summit as "1,250 m" and "4,101 ft" for exactly as
/// long as nothing could compare them.
public enum WidgetFormat {
    /// Trail-length style: locale-aware, and rounded the way a road sign
    /// rounds — "4.2 km", "2.6 mi".
    public static func length(
        meters: Double,
        locale: Locale = .current
    ) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(
                .measurement(width: .abbreviated, usage: .road)
                    .locale(locale)
            )
    }

    /// Elevation style: whole metres, or whole feet where that is the local
    /// unit, and never promoted to kilometres — a 1,250 m summit is 1,250 m
    /// high, not "1.2 km" high, which is what `.road` and `.general` would
    /// both make of it. That is the whole reason this cannot simply be
    /// ``length(meters:locale:)``, and it is also why the unit has to be
    /// chosen by hand: there is no usage that means "a height".
    ///
    /// Chosen by ``prefersImperialRoadUnits(in:)`` rather than by
    /// `measurementSystem`, so the height agrees with the distance beside it
    /// in every locale rather than in most of them. See that helper for the
    /// eighteen where the two answers part company.
    ///
    /// `width` is `.wide` for a sentence read aloud, which is the app's
    /// `HikeFormat.spokenElevation`: a speech synthesiser handed "535 m" is
    /// being asked to guess, and the unit it hears is chosen the same way the
    /// one on the chart is.
    public static func elevation(
        meters: Double,
        locale: Locale = .current,
        width: Measurement<UnitLength>.FormatStyle.UnitWidth = .abbreviated
    ) -> String {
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

    /// Elapsed-time style — "1:03:12", "12:40". Whole seconds, because this
    /// is a stopwatch rather than a measurement.
    ///
    /// Only ever the *spoken* and paused forms of a recording's clock: a
    /// running Live Activity draws `Text(timerInterval:)` instead, which the
    /// system ticks without the app spending an update on it.
    public static func duration(seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded()))
            .formatted(.time(pattern: .hourMinuteSecond))
    }

    /// A time still to come, the way a planned route writes one — "1 hr,
    /// 10 min" — rounded up to the minute and never "0 min": a leg too short
    /// to time still takes a minute to walk. A clock face like
    /// ``duration(seconds:)`` would read as time already spent.
    ///
    /// The app's `HikeFormat.travelTime` is this, rather than the same rule
    /// written twice, and its spoken form is this at `.wide`.
    public static func timeLeft(
        seconds: TimeInterval,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated
    ) -> String {
        let minutes = max(1, (max(0, seconds) / 60).rounded(.up))
        return Duration.seconds(minutes * 60).formatted(
            Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: width)
        )
    }

    /// Time already spent, in the units a planned route's time is written
    /// in — "2 hr, 12 min" — for a figure that stands still between two
    /// writes, where a clock face like ``duration(seconds:)`` would read as
    /// one that had stopped. Whole minutes, rounded down: a walk is not
    /// credited with a minute it has not finished.
    public static func elapsed(
        seconds: TimeInterval,
        width: Duration.UnitsFormatStyle.UnitWidth = .abbreviated
    ) -> String {
        let minutes = (max(0, seconds) / 60).rounded(.down)
        return Duration.seconds(minutes * 60).formatted(
            Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes], width: width)
        )
    }

    /// A walking speed, to one decimal — "4.3 km/h", "2.7 mph". The app's
    /// `HikeFormat.speed` is this, so the stats grid and the Lock Screen
    /// cannot round one speed two ways again.
    ///
    /// `usage: .general`, and no explicit conversion before it, which is what
    /// `HikeFormat.speed` was fixed to and this copy, when it was one, was not. Asking the
    /// locale's measurement system whether to convert is a different question
    /// from asking ICU what the region measures road speed in, and the two
    /// part company in the eighteen locales
    /// ``prefersImperialRoadUnits(in:)`` names: a hiker in Yangon read
    /// "5.0 km/h" on the recording screen and "3.1 mph" on the Lock Screen
    /// panel for the same fix.
    ///
    /// `numberFormatStyle` is kept for the reason `HikeFormat` gives: without
    /// it the style rounds to whole units, and "4 km/h" cannot tell a stroll
    /// from a march.
    public static func speed(
        metersPerSecond: Double,
        locale: Locale = .current
    ) -> String {
        Measurement(value: metersPerSecond, unit: UnitSpeed.metersPerSecond)
            .formatted(
                .measurement(
                    width: .abbreviated,
                    usage: .general,
                    numberFormatStyle: .number.precision(.fractionLength(1))
                )
                .locale(locale)
            )
    }

    /// How much of a trail is done, as the locale writes a whole percentage —
    /// "62%", "62 %", "٦٢٪". Every completion figure is this: the watch's,
    /// the Live Activity's, the widget's, the walk's summary, row and share
    /// card, and the hike screen's progress row. Most used to build their own
    /// out of an integer and an ASCII "%", so a German Lock Screen read "62%"
    /// in the Live Activity and "62 %" in the widget's ring beside it.
    ///
    /// The integer is formatted rather than the fraction, so the figure drawn
    /// is always ``wholePercent(_:)``, the one VoiceOver is told. Formatting
    /// the fraction rounds half to even, and on the fraction's decimal
    /// spelling rather than on the `Double`: the Lock Screen's ring drew 0.625
    /// as "62%" and spoke it as "63%", and the share card printed "62%" under
    /// a summary that said "63%".
    public static func percent(_ fraction: Double, locale: Locale = .current) -> String {
        wholePercent(fraction).formatted(.percent.locale(locale))
    }

    /// The whole number ``percent(_:locale:)`` draws, for the sentences that
    /// speak it — "62 percent complete" — and for a figure drawn without a
    /// sign, as the walk row's ring is.
    ///
    /// A fraction that is not a number reads as none rather than trapping,
    /// because a widget that crashes shows nothing at all.
    public static func wholePercent(_ fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        return Int((fraction * 100).rounded())
    }

    /// The one place a temperature becomes text, for the app's badge and the
    /// widget's alike.
    ///
    /// `usage: .weather` rather than the default `.general`: both convert to
    /// the locale's preferred unit, but only `.weather` asks for the unit that
    /// locale uses *for weather*, which is the question being asked here.
    ///
    /// The precision is pinned at whole degrees rather than left at the
    /// style's default, which carries every digit the provider sent through
    /// the conversion: 12.3456 °C formats as `54.22208°`, in a capsule laid
    /// out for three characters.
    ///
    /// Lives here rather than in the app for the reason ``elevation(meters:locale:width:)``
    /// does: the app computes the reading and the widget renders it, so the
    /// rounding and the unit choice have to be made once. `WeatherReadingFormat`
    /// in the app delegates to this, and its header describes what the two
    /// independent renderings cost when they were allowed to disagree — a
    /// hiker in `en_US` read `12°` on the badge for a reading VoiceOver spoke
    /// as "53.6 degrees Fahrenheit".
    public static func temperature(
        _ measurement: Measurement<UnitTemperature>,
        width: Measurement<UnitTemperature>.FormatStyle.UnitWidth,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        measurement.formatted(
            .measurement(
                width: width,
                usage: .weather,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
            .locale(locale)
        )
    }

    /// The same formatter, for the fixed unit ``SharedWeatherReading`` puts on
    /// the wire.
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

    /// Whether this region measures a road distance in miles.
    ///
    /// The question ``length(meters:locale:)`` asks by passing `usage: .road`,
    /// made available to the two formatters that cannot pass a usage: a height
    /// has no usage of its own, and asking `measurementSystem` instead is a
    /// *different* question that happens to agree in most places. It disagrees
    /// in eighteen of the 1,062 identifiers `Locale.availableIdentifiers`
    /// carries — Liberia is `ussystem`, Myanmar is `uksystem`, and both sign
    /// their roads in kilometres — which is how the app drew "5 km" beside
    /// "4,101 ft" in one stat grid for a reader there.
    ///
    /// Asked by formatting rather than read from a table, because Foundation
    /// exposes no answer and a checked-in table would be a copy of CLDR that
    /// stops matching it. A reference distance is formatted twice, once by
    /// road usage and once forced to kilometres, and the answer is whether the
    /// two disagree. Comparing rendered strings rather than looking for "mi"
    /// is what makes it right in Scottish Gaelic, which abbreviates the mile
    /// `mì`, and in Lakota, which spells both units as words.
    ///
    /// Memoised because it is five times the cost of the formatting it
    /// decides — 4.9 µs against 1.0 µs, measured over 10,000 calls — and the
    /// answer is a property of the locale that cannot change while the process
    /// lives. The map is bounded by the number of distinct identifiers asked
    /// about, which is one on a device and the whole list only in the suites
    /// that sweep it.
    public static func prefersImperialRoadUnits(in locale: Locale) -> Bool {
        let identifier = locale.identifier
        if let known = roadUnits.withLock({ $0[identifier] }) { return known }
        let answer = measureRoadUnits(in: locale)
        roadUnits.withLock { $0[identifier] = answer }
        return answer
    }

    private static let roadUnits = Mutex<[String: Bool]>([:])

    /// Five kilometres: far enough above the metre-to-kilometre threshold that
    /// no locale renders it in the smaller unit, so the only difference the
    /// comparison can find is the one being asked about.
    private static let roadProbeMeters: Double = 5000
    private static let roadProbe = Measurement(
        value: roadProbeMeters,
        unit: UnitLength.meters
    )

    private static func measureRoadUnits(in locale: Locale) -> Bool {
        // Whole units on both sides, so a rounding difference between the two
        // usages cannot be mistaken for a unit difference.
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

/// One labelled number the trail widget draws over its map.
///
/// Deliberately pre-formatted rather than carrying a raw quantity: a widget's
/// view tree is rendered to a static snapshot, so there is no later pass in
/// which a `Text` could reformat itself, and building the entry is the moment
/// at which the right locale is in force.
public struct TrailWidgetMetric: Sendable, Equatable, Identifiable {
    /// What the number is.
    ///
    /// Cases are alphabetical because the linter asks for that; the order the
    /// chips are actually *drawn* in is decided by the builders below, and is
    /// most-useful-first so that truncating for a narrow family drops the
    /// least useful one.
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
    /// Already formatted for the locale in force when this was built.
    public let value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }

    public var id: String { kind.rawValue }

    /// The SF Symbol drawn beside ``value``. Purely decorative: the widget is
    /// a single accessibility element and speaks the target-owned label
    /// and formatted value instead of the glyph.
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

/// The one place each chip is built.
///
/// Every surface that draws these — the widget's trail and recording bands,
/// and both halves of the Live Activity — comes through here, so a figure
/// cannot be rounded one way on a home screen and another on a Lock Screen.
/// Each returns `nil` for a figure there is nothing to say about, which is
/// what implements the "omit the chip rather than draw a dash" rule the
/// builders below rely on.
extension TrailWidgetMetric {
    /// Absent for a route with no elevations, and for a flat one: "Ascent 0 m"
    /// is a chip's width spent saying nothing.
    public static func ascent(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(
            kind: .ascent,
            value: WidgetFormat.elevation(meters: meters, locale: locale)
        )
    }

    /// The whole route, end to end — the figure the status line used to carry
    /// inside a sentence and now carries as a chip of its own.
    ///
    /// Absent for a zero-length route, which is a trail that failed to import
    /// rather than a short walk: "0 m" beside a drawn line is the widget
    /// contradicting itself.
    static func length(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(
            kind: .length,
            value: WidgetFormat.length(meters: meters, locale: locale)
        )
    }

    /// How far a recording has come. The same formatting as ``length(meters:locale:)``
    /// and a different name on purpose: the two occupy the same slot in their
    /// respective bands and read identically, so the only place the difference
    /// survives is what VoiceOver says — "Length 4.2 km" for a route, "Hiked
    /// 1.4 km" for a walk.
    ///
    /// Absent before the walk has moved, when "0 m" says only that the first
    /// two fixes have not landed yet.
    public static func distance(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(
            kind: .distance,
            value: WidgetFormat.length(meters: meters, locale: locale)
        )
    }

    /// Sea level is a real height, so this one is absent only when there is no
    /// live fix to read a height from.
    public static func currentElevation(meters: Double?, locale: Locale) -> Self? {
        guard let meters else { return nil }
        return Self(
            kind: .currentElevation,
            value: WidgetFormat.elevation(meters: meters, locale: locale)
        )
    }

    /// Absent with nothing honest to say — see
    /// ``SharedTrailSnapshot/Walk/secondsLeft`` — and once the trail is done.
    public static func timeLeft(seconds: TimeInterval?) -> Self? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return Self(kind: .timeLeft, value: WidgetFormat.timeLeft(seconds: seconds))
    }

    /// Absent until the walk has covered ground: an average of zero, or none
    /// before the second fix, is not a fact about the walk.
    public static func averageSpeed(metersPerSecond: Double?, locale: Locale) -> Self? {
        guard let metersPerSecond, metersPerSecond > 0 else { return nil }
        return Self(
            kind: .averageSpeed,
            value: WidgetFormat.speed(
                metersPerSecond: metersPerSecond,
                locale: locale
            )
        )
    }

    /// Absent before the first fix lands, when "0 pts" would read as a broken
    /// recording rather than as one that has just started.
    public static func points(_ count: Int?, locale: Locale) -> Self? {
        guard let count, count > 0 else { return nil }
        return Self(
            kind: .points,
            value: count.formatted(.number.locale(locale))
        )
    }
}

public extension TrailWidgetMetric {
    /// The chips a snapshot offers, in order, cut to what the family has room
    /// for.
    ///
    /// Both snapshots and the Live Activity build their band this way and the
    /// rule is the same for each: a figure that is missing is **omitted**
    /// rather than drawn as a dash, so a route imported without elevations
    /// shows fewer chips instead of a row of placeholders. That is what makes
    /// `nil` the right thing for each factory to return, and what makes the order of `candidates` the
    /// whole of the priority — the cut happens after the compact, so a
    /// missing first chip promotes the second rather than costing the slot.
    ///
    /// - Parameter candidates: Most useful first.
    static func band(_ candidates: [TrailWidgetMetric?], limit: Int) -> [TrailWidgetMetric] {
        guard limit > 0 else { return [] }
        return Array(candidates.compactMap(\.self).prefix(limit))
    }

}

extension SharedTrailSnapshot: TrailWidgetMetricSource {}
extension SharedRecordingSnapshot: TrailWidgetMetricSource {}

/// Something a widget can draw a band of stat chips for.
///
/// The package decides which figures a snapshot offers and formats their
/// values. The widget target supplies localized labels and joins them into
/// its single accessibility element.
public protocol TrailWidgetMetricSource {
    /// This snapshot's chips, most useful first, truncated to whatever the
    /// widget family has width for.
    func metrics(limit: Int, locale: Locale) -> [TrailWidgetMetric]
}

public extension SharedTrailSnapshot {
    /// The stat chips for this trail, most useful first: one for each slot
    /// below that this snapshot has a figure for, cut to the `limit` the
    /// caller's widget family has width for, so a narrower family gives up
    /// the last of them first.
    ///
    /// A widget is a glance, not a report, so the band carries one fact about
    /// height rather than four. Ascent is that fact — it is what separates a
    /// stroll from a climb, and the one thing the map behind it cannot draw.
    /// The high point and the descent were dropped for saying nearly the same
    /// thing twice over: on a loop the descent *is* the ascent, and a summit
    /// height is a number to read in the app rather than to glance at on a
    /// home screen.
    ///
    /// ``TrailWidgetMetric/length(meters:locale:)`` takes the second slot, and
    /// it is second rather than first because the two are asked in that order:
    /// a hiker deciding whether to set off wants to know how hard it is before
    /// how far it is, and the map behind the chips already shows the shape the
    /// length describes. It is here at all because the drawn status line it
    /// used to hide inside is gone — every family draws both of these, which
    /// is why ``TrailWidgetLayout/metricLimit`` now starts at two.
    ///
    /// The hiker's own elevation is the third and is the one a narrow family
    /// gives up, because it is the only one of the three the widget can do
    /// without: the ribbon along the bottom, or the bar on a route with no
    /// heights, already says how far along the trail they are, and a height is
    /// the detail behind that rather than the fact.
    /// It is present only while there is a live fix to read it from.
    ///
    /// A missing figure is omitted rather than drawn as a dash: a route
    /// imported without elevations should show fewer chips, not a row of
    /// placeholders.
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
    /// The same three slots a trail's band has, answered with the walk's own
    /// figures: what has been climbed, how far it has come, and how fast it is
    /// being walked. Climb and distance are deliberately in the trail's order
    /// rather than the other way round, so the pair in the widget's top-right
    /// corner does not swap places the moment a hiker starts recording along
    /// the trail they were following.
    ///
    /// Distance is here because the status line that used to carry it is no
    /// longer drawn; average speed is the one a narrow family gives up, which
    /// is the trail band's rule applied to the same widths.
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
