//
//  TrailStatsComponents.swift
//  OpenWidget
//
//  The pieces the Trail Stats widget is assembled from: the heading block,
//  the progress bar with its figure, the medium size's lines, and the large
//  size's grid and elevation profile.
//
//  None of them speaks. The widget is one accessibility element and says
//  `TrailStatsPresentation.accessibilityValue(showing:weather:)`, so every
//  glyph and chart here is decoration to VoiceOver.
//

import OpenHikesShared
import SwiftUI
import WidgetKit

/// The spacings the pieces share, so the medium and the large size keep one
/// rhythm.
enum TrailStatsMetrics {
    /// The least room between the heading block and what follows it.
    static let sectionSpacing: Double = 6
    static let glyphSpacing: Double = 4
    /// How far a line of figures may shrink before it truncates. A long
    /// translation, or text set larger, shrinks; it does not lose its end.
    static let minimumScale: Double = 0.7
}

/// The title, the figure the widget leads with, and what stands under it.
struct TrailStatsHeading: View {
    let presentation: TrailStatsPresentation
    /// The large size has the room to set its heading a size up.
    var isLarge = false
    /// Off where the size draws a grid that says what the detail says.
    var showsDetail = true

    private enum Metrics {
        static let detailSpacing: Double = 1
        static let chipSpacing: Double = 10
        /// Far enough ahead that no recording reaches it; see
        /// `HikeActivityElapsed`, which ticks its clock the same way.
        static let openEnded: TimeInterval = 60 * 60 * 24 * 7
        static let headingScale: Double = 0.6
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.detailSpacing) {
            title
            heading
                .font(.system(isLarge ? .title : .title2, design: .rounded).weight(.bold))
                .monospacedDigit()
                .minimumScaleFactor(Metrics.headingScale)
            if showsDetail {
                detail
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(TrailStatsMetrics.minimumScale)
            }
        }
        .lineLimit(1)
    }

    /// One line, as long as the column: it runs to the edge of the map
    /// before it truncates.
    private var title: some View {
        HStack(spacing: TrailStatsMetrics.glyphSpacing) {
            switch presentation.stateGlyph {
            case .recording:
                Image(systemName: "circle.fill")
                    .imageScale(.small)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
            case .paused:
                Image(systemName: "pause.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            case nil:
                EmptyView()
            }
            Text(presentation.title)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var heading: some View {
        switch presentation.heading {
        case let .clock(start):
            Text(timerInterval: start...start.addingTimeInterval(Metrics.openEnded), countsDown: false)
        case let .text(text):
            Text(text)
        }
    }

    @ViewBuilder private var detail: some View {
        if let words = presentation.detail {
            Text(words)
        } else if !presentation.chips.isEmpty {
            HStack(spacing: Metrics.chipSpacing) {
                ForEach(presentation.chips) { chip in
                    HStack(spacing: TrailStatsMetrics.glyphSpacing) {
                        Image(systemName: chip.symbolName)
                            .imageScale(.small)
                            .accessibilityHidden(true)
                        Text(chip.value)
                    }
                }
            }
        }
    }
}

/// How much of the trail is done: a bar, and the figure under its middle.
struct TrailStatsProgressBar: View {
    let progress: TrailStatsPresentation.Progress
    let tint: Color

    private enum Metrics {
        static let height: Double = 5
        static let trackOpacity: Double = 0.28
        static let figureSpacing: Double = 2
    }

    var body: some View {
        VStack(spacing: Metrics.figureSpacing) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(Metrics.trackOpacity))
                    Capsule()
                        .fill(tint)
                        .frame(width: proxy.size.width * progress.fraction.clamped(to: 0...1))
                }
            }
            .frame(height: Metrics.height)

            Text(progress.percent)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// The medium size's lower lines: a glyph and a few words each.
struct TrailStatsLines: View {
    let lines: [TrailStatsPresentation.Line]

    private enum Metrics {
        static let spacing: Double = 2
        static let topSpacing: Double = 4
        /// One width for every glyph, so the words of two lines start level.
        static let glyphWidth: Double = 16
    }

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: Metrics.spacing) {
                ForEach(lines) { line in
                    HStack(spacing: TrailStatsMetrics.glyphSpacing) {
                        Image(systemName: line.symbolName)
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            .frame(width: Metrics.glyphWidth)
                            .accessibilityHidden(true)
                        Text(line.text)
                    }
                }
            }
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(TrailStatsMetrics.minimumScale)
            .padding(.top, Metrics.topSpacing)
        }
    }
}

/// The large size's figures: each a number over what it is, three to a row.
///
/// Two to a row and set larger where there is no profile under them: the
/// figures are then all the lower half holds, and at three to a row they
/// would leave most of it empty.
struct TrailStatsGrid: View {
    let metrics: [TrailWidgetMetric]
    var isProminent = false

    private enum Metrics {
        static let columns = 3
        static let prominentColumns = 2
        static let columnSpacing: Double = 8
        static let rowSpacing: Double = 10
        static let prominentRowSpacing: Double = 16
        static let captionSpacing: Double = 1
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: Metrics.columnSpacing, alignment: .topLeading),
            count: isProminent ? Metrics.prominentColumns : Metrics.columns
        )
    }

    var body: some View {
        if !metrics.isEmpty {
            LazyVGrid(
                columns: columns,
                alignment: .leading,
                spacing: isProminent ? Metrics.prominentRowSpacing : Metrics.rowSpacing
            ) {
                ForEach(metrics) { metric in
                    VStack(alignment: .leading, spacing: Metrics.captionSpacing) {
                        Text(metric.value)
                            .font(.system(isProminent ? .title2 : .subheadline, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                        Text(metric.spokenLabel)
                            .font(isProminent ? .footnote : .caption2)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(TrailStatsMetrics.minimumScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// The shape of the route's climb, with the hiker's place on it.
///
/// One `Canvas`, for the reason `TrailMapView` is one: the line, the fill
/// under it and the mark have to agree on where a height is, and they do
/// when one function places all three.
///
/// The ground behind the hiker is not shaded apart from the ground ahead.
/// The payload says where the hiker is, not which way they are walking, and
/// a walk heading back down the route has its start ahead of it.
///
/// Each walked piece of the route is a line of its own, with its own fill
/// under it (``TrailStatsProfile/runs``). A lift or a drive between two of
/// them is a gap, never a slope: the route counts no climb there.
struct TrailStatsProfileChart: View {
    let profile: TrailStatsProfile
    let tint: Color

    private enum Metrics {
        /// Room above the highest point for the hiker's mark.
        static let topInset: Double = 7
        /// The least fill under the lowest point, so it is not a bare edge.
        static let floorInset: Double = 4
        static let lineWidth: Double = 2
        static let fillTopOpacity: Double = 0.38
        static let fillBottomOpacity: Double = 0.06
        static let markRadius: Double = 4.5
        static let markRingWidth: Double = 2
        static let dropOpacity: Double = 0.5
        static let leastHeight: Double = 28
    }

    var body: some View {
        Canvas { context, size in
            for run in profile.runs {
                let points = Self.points(of: run, of: profile, in: size)
                guard let first = points.first, let last = points.last else { continue }
                var line = Path()
                line.addLines(points)
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()
                context.fill(
                    area,
                    with: .linearGradient(
                        Gradient(colors: [
                            tint.opacity(Metrics.fillTopOpacity),
                            tint.opacity(Metrics.fillBottomOpacity),
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )
                // A piece too short for a second height is still drawn: the
                // round cap makes a dot of its one point.
                if points.count == 1 { line.addLine(to: first) }
                context.stroke(
                    line,
                    with: .color(tint),
                    style: StrokeStyle(lineWidth: Metrics.lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
            if let position = profile.position {
                Self.drawMark(at: Self.point(at: position, of: profile, in: size), tint: tint, size: size, in: &context)
            }
        }
        .frame(minHeight: Metrics.leastHeight, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    /// Where `fraction` of the way along the route is drawn.
    static func point(at fraction: Double, of profile: TrailStatsProfile, in size: CGSize) -> CGPoint {
        let rise = max(0, size.height - Metrics.topInset - Metrics.floorInset)
        return CGPoint(
            x: fraction.clamped(to: 0...1) * size.width,
            y: Metrics.topInset + (1 - profile.level(at: fraction)) * rise
        )
    }

    /// Where the heights of one walked piece are drawn, in order.
    static func points(of run: Range<Int>, of profile: TrailStatsProfile, in size: CGSize) -> [CGPoint] {
        let last = max(1, profile.levels.count - 1)
        return run.map { point(at: Double($0) / Double(last), of: profile, in: size) }
    }

    /// The hiker: a dot on the line, and a hairline down to the foot of the
    /// chart so the eye finds how far along it is.
    private static func drawMark(at point: CGPoint, tint: Color, size: CGSize, in context: inout GraphicsContext) {
        var drop = Path()
        drop.move(to: point)
        drop.addLine(to: CGPoint(x: point.x, y: size.height))
        context.stroke(drop, with: .color(tint.opacity(Metrics.dropOpacity)), lineWidth: 1)

        let dot = Path(ellipseIn: CGRect(
            x: point.x - Metrics.markRadius,
            y: point.y - Metrics.markRadius,
            width: Metrics.markRadius * 2,
            height: Metrics.markRadius * 2
        ))
        context.fill(dot, with: .color(tint))
        context.stroke(dot, with: .color(.white), lineWidth: Metrics.markRingWidth)
    }
}
