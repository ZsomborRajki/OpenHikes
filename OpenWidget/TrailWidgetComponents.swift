//
//  TrailWidgetComponents.swift
//  OpenWidget
//
//  The small, size-aware pieces the widget bodies are assembled from: the
//  per-family layout decisions, the top line and the chips on it, the progress
//  hairline along the bottom, and the one sentence VoiceOver reads instead of
//  all of them. Kept apart from TrailWidget.swift so each can be reasoned
//  about — and, for the layout and the speech, tested — without a rendered
//  widget around it. The elevation ribbon and the bottom line have files of
//  their own (`TrailWidgetRibbon`, `TrailWidgetFooter`).
//

import OpenHikesShared
import SwiftUI
import WidgetKit

/// The size-dependent decisions the widget draws with, pulled out of the view
/// so they can be checked for every family without rendering one.
///
/// Home Screen families only. The accessory families draw no map, no chips and
/// no bar, so none of these numbers has anything to decide for them —
/// see `TrailWidget.accessoryFamilies` and `TrailWidgetAccessories.swift`.
struct TrailWidgetLayout: Equatable {
    /// The room the bottom line takes, with the gap under it: what the map
    /// is darkened behind, and what a line with no map under it keeps clear.
    static let footerHeight: Double = 20
    /// Between the bottom line and the ribbon or the bar under it.
    static let footerSpacing: Double = 4

    let routeLineWidth: Double
    let padding: Double
    /// How tall the elevation ribbon stands on the widget's bottom edge,
    /// where the line above leaves it the room. The large widget has the
    /// room to draw the climb taller.
    let ribbonHeight: Double
    /// The least the ribbon is drawn at, whatever is over it: a line drawn
    /// over the map of a route it has since outgrown can run out of the
    /// widget's foot. Low enough that the ribbon and the hiker's mark on it
    /// still stand clear of a trail that fills the map of the widest
    /// widget, which is the least room there is
    /// (`TrailWidgetRibbon.height(under:within:width:)`).
    let leastRibbonHeight: Double
    /// How many stat chips are stacked in the top-right corner beside the
    /// temperature. The chips are ordered most-useful-first, so truncating to
    /// this drops the least useful one — see
    /// ``SharedTrailSnapshot/metrics(limit:locale:)``.
    let metricLimit: Int

    init(family: WidgetFamily) {
        let isSmall = family == .systemSmall
        routeLineWidth = isSmall ? 3 : 4
        padding = isSmall ? 12 : 14
        ribbonHeight = family == .systemLarge ? Self.largeRibbonHeight : Self.compactRibbonHeight
        leastRibbonHeight = family == .systemLarge ? Self.largeLeastRibbonHeight : Self.compactLeastRibbonHeight
        // Three is every chip there is, and two is the floor rather than one:
        // the climb and the length are what the top-right corner exists to
        // say, and a 155 pt square that gave up the length would be a widget
        // showing a trail without saying how long it is. The third — the
        // hiker's own height, or a recording's average speed — is the one
        // that has somewhere else to be read.
        metricLimit = isSmall ? 2 : 3
    }

    private static let compactRibbonHeight: Double = 16
    private static let largeRibbonHeight: Double = 30
    private static let compactLeastRibbonHeight: Double = 9
    private static let largeLeastRibbonHeight: Double = 14
}

/// The stat chips — each a glyph and a number — stacked down the widget's
/// top-right corner, one per line.
///
/// Stacked rather than side by side because side by side did not fit: on a
/// small widget the climb and the length shared about 131 points with the
/// temperature, truncated, and drew no figure at all. One per line gives each
/// number the corner's whole width.
///
/// Both the glyph and the text are hidden from VoiceOver by the
/// `.accessibilityHidden(true)` below — every widget body that uses this
/// collapses to one accessibility element and speaks
/// ``TrailWidgetMetric/accessibilityPhrase`` instead, because a row of
/// unlabelled arrows read out one at a time says nothing.
struct TrailWidgetMetricRow: View {
    let metrics: [TrailWidgetMetric]
    /// Light-on-map, matching whatever the status line beside it decided.
    let onMap: Bool

    private enum Metrics {
        static let spacing: Double = 2
        static let glyphSpacing: Double = 2.5
        static let mapOpacity: Double = 0.85
    }

    var body: some View {
        if !metrics.isEmpty {
            VStack(alignment: .trailing, spacing: Metrics.spacing) {
                ForEach(metrics) { metric in
                    TrailWidgetChip(
                        symbolName: metric.symbolName,
                        value: metric.value,
                        spacing: Metrics.glyphSpacing
                    )
                }
            }
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(
                onMap
                    ? AnyShapeStyle(Color.white.opacity(Metrics.mapOpacity))
                    : AnyShapeStyle(.secondary)
            )
            .accessibilityHidden(true)
        }
    }
}

/// A glyph and its figure. Every chip on the two widgets and the Live
/// Activity is one; the font, the color and the spacing are its surface's.
struct TrailWidgetChip: View {
    let symbolName: String
    let value: String
    let spacing: Double

    var body: some View {
        HStack(spacing: spacing) {
            Image(systemName: symbolName)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(value)
        }
    }
}

/// The line across the top of the widget: whatever the caller puts on the
/// left, and the stat chips hard against the right edge.
///
/// A container rather than three fixed slots, because the two states put
/// different things on the left — a trail leads with the temperature, a
/// recording leads with the glyph that says whether it is still capturing —
/// and the only thing they genuinely share is this arrangement.
///
/// `firstTextBaseline`, so the temperature sits on the first chip's line
/// however the reader has sized their text. Centre alignment drifts them apart
/// as soon as the glyphs and the digits disagree about height, which at
/// caption2 they do.
struct TrailWidgetHeaderRow<Leading: View>: View {
    let metrics: [TrailWidgetMetric]
    /// Light-on-map, matching whatever the chips beside it decided.
    let onMap: Bool
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HeaderMetrics.spacing) {
            leading
            Spacer(minLength: 0)
            TrailWidgetMetricRow(metrics: metrics, onMap: onMap)
        }
        .lineLimit(1)
        .minimumScaleFactor(HeaderMetrics.minimumScale)
    }
}

/// ``TrailWidgetHeaderRow``'s numbers, outside it because a generic type
/// cannot hold a `static let`.
private enum HeaderMetrics {
    static let spacing: Double = 8
    /// How far the row may shrink before it truncates. A small widget in a
    /// Fahrenheit region draws `-12°` beside two chips inside 131 points, and
    /// a reader on a larger Dynamic Type size draws all of it bigger; scaling
    /// is the failure that keeps every figure readable, where truncation drops
    /// one.
    static let minimumScale: Double = 0.75
}

/// The temperature in the widget's top-left corner.
///
/// No condition symbol beside it, deliberately. The app's badge draws one
/// because it has a capsule to itself and a hiker looking straight at it; here
/// the corner is four characters wide over a map, and a second glyph would
/// cost more legibility than a sun tells anyone who can see out of a window.
/// The number is the part that cannot be guessed.
///
/// **With the Apple Weather mark under it.** The number is WeatherKit's data,
/// and WeatherKit's terms require the mark wherever that data is displayed —
/// App Review holds the app to it under guideline 5.2.5.
///
/// Hung below the number in an overlay rather than stacked with it, because
/// layout never sees an overlay: the corner keeps the width of `-12°C`, and
/// the chips beside it keep every point they had. Stacked, " Weather" is the
/// wider of the two lines, and on a small widget it truncated both chips. The
/// row below the header is map, so the mark lands on the scrim rather than on
/// anything it could collide with.
///
/// Text, not Apple's published image: a widget renders a snapshot and cannot
/// wait on a download. See ``SharedWeatherReading/attributionMark``.
struct TrailWidgetTemperature: View {
    let text: String
    let onMap: Bool

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: SharedWeatherReading.attributionMark)
                    .font(.system(size: Metrics.markSize, weight: .medium))
                    .fixedSize()
                    // Its top on the number's bottom: directly underneath.
                    .alignmentGuide(.bottom) { $0[.top] }
            }
            .foregroundStyle(onMap ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            .accessibilityHidden(true)
    }

    private enum Metrics {
        /// Smaller than the number it credits, and no smaller than the
        /// smallest text the system draws on a Home Screen widget.
        static let markSize: CGFloat = 9
    }
}

/// The hairline along the bottom edge showing how much of the trail is behind
/// the hiker.
///
/// Drawn only while there is a live fix — without one there is no progress to
/// report, and an empty track would read as "none of it done" rather than as
/// "not being walked". A recording never draws one at all; see
/// `RecordingWidgetContent` for why it has no denominator to be a fraction of.
///
/// Only for a route with no heights. One that has them draws its progress on
/// the shape of its climb instead — see `TrailWidgetRibbon`.
struct TrailWidgetProgressBar: View {
    let fraction: Double
    let tint: Color
    let onMap: Bool

    private enum Metrics {
        static let height: Double = 2.5
        static let trackOpacity: Double = 0.35
        static let mapTrackOpacity: Double = 0.45
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        onMap
                            ? AnyShapeStyle(Color.white.opacity(Metrics.mapTrackOpacity))
                            : AnyShapeStyle(Color.secondary.opacity(Metrics.trackOpacity))
                    )
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * fraction.clamped(to: 0...1))
            }
        }
        .frame(height: Metrics.height)
        .accessibilityHidden(true)
    }
}

/// Neither a trail nor a recording to draw: what both Home Screen widgets
/// show until a trail is selected in the app.
struct TrailWidgetEmptyState: View {
    private static let spacing: Double = 6

    var body: some View {
        VStack(spacing: Self.spacing) {
            Image(systemName: "figure.hiking")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Select a trail in OpenHikes")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The plain fill the other two states stand on, without a map on it.
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

/// What the widget's single accessibility element says after the trail's name.
///
/// One place rather than one per state, because the widget is a glance and the
/// spoken version is the whole of it for a reader who cannot take that glance:
/// nothing on a Home Screen family is drawn *and* spoken any more — the status
/// line is gone from the screen, the chips are `accessibilityHidden`, and the
/// temperature has no words of its own. Two spellings of this would be two
/// widgets, and only one of them would get fixed.
///
/// The order is the order the facts are wanted in: where the walk stands, with
/// what the bottom line adds to that, then the figures behind it, then the
/// conditions it is happening in. Anything missing is omitted rather than
/// announced, which is the same rule the chips follow.
///
/// **Nothing is said twice.** `status` is deliberately the *part* of a
/// snapshot's status line the chips do not carry — `progressStatusText` for a
/// trail, `pointCountText` for a recording — rather than the line itself,
/// because the figures that line used to have to itself are chips now. Passing
/// `statusText` here would read "2.6 km, Ascent 420 m, Length 2.6 km" to
/// someone who cannot see that it is one number.
enum TrailWidgetSpeech {
    /// - Parameter footer: the bottom line, if one is drawn. Its chip is the
    ///   header's overflow, so it is said after the header's chips.
    static func spoken(
        status: String?,
        metrics: String,
        weather: SharedWeatherReading?,
        footer: TrailWidgetFooter? = nil
    ) -> WidgetSpokenValue {
        let after = [metrics, footer?.metric?.accessibilityPhrase, weather?.spoken()]
        return WidgetSpokenValue(
            [status.map { .words($0) }] + (footer?.spoken ?? []) + after.map { $0.map { .words($0) } }
        )
    }

    /// The same as words alone, a recording's clock as it was written.
    static func value(
        status: String?,
        metrics: String,
        weather: SharedWeatherReading?,
        footer: TrailWidgetFooter? = nil
    ) -> String {
        spoken(status: status, metrics: metrics, weather: weather, footer: footer).words
    }
}
