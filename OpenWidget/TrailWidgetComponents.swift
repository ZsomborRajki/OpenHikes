//
//  TrailWidgetComponents.swift
//  OpenWidget
//
//  The pieces the Home Screen widgets are assembled from: the layout of each
//  family, the top line and its chips, the hairline, the empty state, and what
//  VoiceOver is told. The ribbon and the bottom line are `TrailWidgetRibbon` and
//  `TrailWidgetFooter`.
//

import OpenHikesShared
import SwiftUI
import WidgetKit

/// The size-dependent decisions the widget draws with, apart from the view so
/// that a test can check every family. Home Screen families only.
struct TrailWidgetLayout: Equatable {
    /// The room the bottom line takes, with the gap under it: the map is darkened
    /// behind it, and a line with no map under it keeps clear of it.
    static let footerHeight: Double = 20
    /// Between the bottom line and the ribbon or the bar under it.
    static let footerSpacing: Double = 4

    let routeLineWidth: Double
    let padding: Double
    /// How tall the elevation ribbon stands on the widget's bottom edge, where
    /// the line above leaves it the room.
    let ribbonHeight: Double
    /// The least the ribbon is drawn at, whatever is over it: a line can run out
    /// of the widget's foot, over the map of a route it has since outgrown. Low
    /// enough to stand clear of a trail that fills the map of the widest widget,
    /// which leaves the least room
    /// (`TrailWidgetRibbon.height(under:within:width:)`).
    let leastRibbonHeight: Double
    /// How many stat chips the top-right corner takes. They come most useful
    /// first (``SharedTrailSnapshot/metrics(limit:locale:)``).
    let metricLimit: Int

    init(family: WidgetFamily) {
        let isSmall = family == .systemSmall
        routeLineWidth = isSmall ? 3 : 4
        padding = isSmall ? 12 : 14
        ribbonHeight = family == .systemLarge ? Self.largeRibbonHeight : Self.compactRibbonHeight
        leastRibbonHeight = family == .systemLarge ? Self.largeLeastRibbonHeight : Self.compactLeastRibbonHeight
        // Never fewer than two: a trail's climb and its length. The third, the
        // hiker's height or the average speed, can be read elsewhere.
        metricLimit = isSmall ? 2 : 3
    }

    private static let compactRibbonHeight: Double = 16
    private static let largeRibbonHeight: Double = 30
    private static let compactLeastRibbonHeight: Double = 9
    private static let largeLeastRibbonHeight: Double = 14
}

/// The stat chips, stacked down the widget's top-right corner.
///
/// One a line, because side by side they do not fit: on a small widget two
/// chips and the temperature share about 131 points, and truncate. Hidden from
/// VoiceOver, because the widget's one element speaks
/// ``TrailWidgetMetric/accessibilityPhrase`` for each.
struct TrailWidgetMetricColumn: View {
    let metrics: [TrailWidgetMetric]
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

/// A glyph and its figure: every chip on the two widgets and the Live Activity.
/// The font, the color and the spacing are its surface's.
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

/// The line across the top of the widget: whatever the caller puts on the left,
/// and the stat chips against the right edge.
///
/// `firstTextBaseline`, so that the temperature stays on the first chip's line
/// at every text size.
struct TrailWidgetHeaderRow<Leading: View>: View {
    let metrics: [TrailWidgetMetric]
    let onMap: Bool
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HeaderMetrics.spacing) {
            leading
            Spacer(minLength: 0)
            TrailWidgetMetricColumn(metrics: metrics, onMap: onMap)
        }
        .lineLimit(1)
        .minimumScaleFactor(HeaderMetrics.minimumScale)
    }
}

/// ``TrailWidgetHeaderRow``'s numbers, outside it because a generic type
/// cannot hold a `static let`.
private enum HeaderMetrics {
    static let spacing: Double = 8
    /// How far the row may shrink before it truncates, which drops a figure where
    /// shrinking keeps every one readable. A Fahrenheit region draws `-12°` beside
    /// two chips inside 131 points, and larger text needs more.
    static let minimumScale: Double = 0.75
}

/// The temperature in the widget's top-left corner. No condition symbol: the
/// corner is four characters wide over a map.
///
/// **With the Apple Weather mark under it**, which WeatherKit's terms require
/// wherever its data is shown, and App Review checks (guideline 5.2.5).
///
/// The mark hangs in an overlay, which layout never sees. Stacked, " Weather"
/// is the wider of the two lines, and on a small widget it truncates both
/// chips. Text and not Apple's image, because a widget cannot wait for a
/// download (``SharedWeatherReading/attributionMark``).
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
                    // Its top on the number's bottom.
                    .alignmentGuide(.bottom) { $0[.top] }
            }
            .foregroundStyle(onMap ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            .accessibilityHidden(true)
    }

    private enum Metrics {
        /// The smallest text the system draws on a Home Screen widget.
        static let markSize: CGFloat = 9
    }
}

/// The hairline that says how much of the trail is behind the hiker
/// (``SharedTrailSnapshot/progressFraction``). Drawn only where something says
/// how much: an empty track would read as "none of it done". On the Home Screen
/// a route with heights has a `TrailWidgetRibbon` to say it on instead.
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

/// What both Home Screen widgets show with no trail to draw: none is selected
/// in the app, or the app has filed nothing for the one the widget is set to.
///
/// **The second has to be true of a deleted hike too.** The widget cannot tell
/// one from a trail the app has yet to file, because ``SharedHikeCatalog`` can
/// still list it. So it never promises that opening the app is enough.
struct TrailWidgetEmptyState: View {
    let isPinned: Bool

    private enum Metrics {
        static let spacing: Double = 6
        static let lineSpacing: Double = 2
        static let minimumScale: Double = 0.75
    }

    var body: some View {
        // The longest translations fill the smallest widget without the glyph.
        ViewThatFits(in: .vertical) {
            VStack(spacing: Metrics.spacing) {
                Image(systemName: "figure.hiking")
                    .font(.title2)
                    .accessibilityHidden(true)
                message
            }
            message
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(Metrics.minimumScale)
        .accessibilityElement(children: .combine)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var message: some View {
        VStack(spacing: Metrics.lineSpacing) {
            if isPinned {
                Text("Trail not loaded")
                    .fontWeight(.semibold)
                Text("Open OpenHikes or choose another trail")
            } else {
                Text("Select a trail in OpenHikes")
            }
        }
        .font(.caption)
    }
}

/// What the widget's single accessibility element says after the trail's name:
/// where the walk stands, the figures, then the temperature. Anything missing
/// is left out, as a chip is.
///
/// **Nothing is said twice.** `status` is the part of a snapshot's status line
/// that no chip carries, `spokenProgressStatusText(locale:)` for a trail and
/// `pointCountText` for a recording. The whole status would say the length again:
/// "2.6 kilometers, Ascent 420 meters, Length 2.6 kilometers".
enum TrailWidgetSpeech {
    /// - Parameter footer: the bottom line, if one is drawn. Its chip is the
    ///   header's overflow, so it is said after the header's.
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
}
