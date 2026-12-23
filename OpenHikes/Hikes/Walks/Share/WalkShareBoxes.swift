//
//  WalkShareBoxes.swift
//  OpenHikes
//
//  The three boxes a share card carries: the trail's name over the walk's
//  figures, the trail's line, and its heights. Drawn at their natural size
//  times a metric by the one canvas behind the editor and the export
//  (``WalkShareCanvas``), so nothing here is a fixed number of points or a
//  material.
//

import Algorithms
import SwiftUI

/// What both styles put round a box. A card's frost and tint are drawn by the
/// canvas (``WalkShareFrostLayer``), at the place this reports
/// (``WalkShareFrostKey``).
struct WalkShareBacking: ViewModifier {
    let style: WalkShareBoxStyle
    let metric: CGFloat
    /// Whether the box is white text: a card's tint is then darkened as far as
    /// the picture needs, and a bare box gets a slight shadow. A line has a
    /// casing.
    var isText = false

    static let cardPadding: CGFloat = 14
    static let barePadding: CGFloat = 6
    static let cornerRadius: CGFloat = 18
    private static let hairlineOpacity: CGFloat = 0.22
    private static let hairlineWidth: CGFloat = 0.75

    static func padding(for style: WalkShareBoxStyle) -> CGFloat {
        style == .card ? cardPadding : barePadding
    }

    func body(content: Content) -> some View {
        switch style {
        case .card:
            let shape = RoundedRectangle(cornerRadius: Self.cornerRadius * metric)
            content
                .padding(Self.cardPadding * metric)
                .overlay {
                    shape.strokeBorder(
                        .white.opacity(Self.hairlineOpacity),
                        lineWidth: max(0.5, Self.hairlineWidth * metric)
                    )
                }
                .anchorPreference(key: WalkShareFrostKey.self, value: .bounds) { bounds in
                    [WalkShareFrostPatch(bounds: bounds, cornerRadius: Self.cornerRadius * metric, isText: isText)]
                }
        case .bare:
            content
                .padding(Self.barePadding * metric)
                .shadow(
                    color: .black.opacity(isText ? WalkShareMetrics.shadowOpacity : 0),
                    radius: 3 * metric,
                    y: 1 * metric
                )
        }
    }
}

/// Its one view as wide as it wants to be up to `limit`, and as tall as it is
/// at that width.
///
/// `fixedSize()` under a `frame(maxWidth:)` takes the height at the ideal
/// width, with every line unwrapped, so a name that then wraps overflows.
/// `ImageRenderer` lays out once, so the size has to be right the first time.
private struct WalkShareHuggingWidth: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: limit, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: limit, height: nil))
    }
}

/// The trail's name, the day it was walked, and the chosen figures: in one
/// row where the card is wide enough, and in two where it is not.
struct WalkShareStatsBox: View {
    let figures: WalkShareFigures
    let shown: [WalkShareStat]
    let showsDate: Bool
    let style: WalkShareBoxStyle
    let metric: CGFloat
    /// In the card's points: the card inside its margins, whatever the box's
    /// scale.
    let widthLimit: CGFloat

    private static let titleSize: CGFloat = 24
    private static let titleScaleFloor: CGFloat = 0.8
    private static let dateSize: CGFloat = 13
    private static let dateOpacity: CGFloat = 0.85
    private static let columnSpacing: CGFloat = 18
    private static let rowSpacing: CGFloat = 9
    private static let labelSize: CGFloat = 9.5
    private static let labelTracking: CGFloat = 0.6
    private static let labelOpacity: CGFloat = 0.8
    private static let numberSize: CGFloat = 21
    private static let unitSize: CGFloat = 12.5
    private static let unitOpacity: CGFloat = 0.85

    var body: some View {
        // A figure with nothing true to say leaves the box.
        let rows = shown.compactMap { stat in figures.value(of: stat).map { (stat, $0) } }
        let padding = WalkShareBacking.padding(for: style) * metric
        WalkShareHuggingWidth(limit: max(0, widthLimit - padding * 2)) {
            VStack(alignment: .leading, spacing: Self.rowSpacing * metric) {
                VStack(alignment: .leading, spacing: 3 * metric) {
                    Text(figures.title)
                        .font(.system(size: Self.titleSize * metric, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(Self.titleScaleFloor)
                        .multilineTextAlignment(.leading)
                    if showsDate {
                        Text(figures.dateText())
                            .font(.system(size: Self.dateSize * metric, weight: .medium))
                            .opacity(Self.dateOpacity)
                            .lineLimit(1)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Self.columnSpacing * metric) {
                        ForEach(rows, id: \.0) { stat, value in
                            figure(stat, value)
                        }
                    }
                    Grid(
                        alignment: .leading,
                        horizontalSpacing: Self.columnSpacing * metric,
                        verticalSpacing: Self.rowSpacing * metric
                    ) {
                        ForEach(rows.chunks(ofCount: 2), id: \.startIndex) { pair in
                            GridRow {
                                ForEach(pair, id: \.0) { stat, value in
                                    figure(stat, value)
                                }
                            }
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .modifier(WalkShareBacking(style: style, metric: metric, isText: true))
        // Straight on the picture, the figures stand on ``WalkShareScrim``.
        .anchorPreference(key: WalkShareScrimKey.self, value: .bounds) { style == .bare ? $0 : nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hike Figures")
        .accessibilityValue(figures.spokenSummary(of: shown, showsDate: showsDate))
    }

    private func figure(_ stat: WalkShareStat, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2 * metric) {
            Text(stat.label.uppercased())
                .font(.system(size: Self.labelSize * metric, weight: .semibold))
                .tracking(Self.labelTracking * metric)
                .opacity(Self.labelOpacity)
            Text(sized(value))
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func sized(_ value: String) -> AttributedString {
        var text = AttributedString()
        for run in WalkShareFigureText.runs(of: value) {
            var part = AttributedString(run.text)
            if run.isNumber {
                part.font = .system(size: Self.numberSize * metric, weight: .bold, design: .rounded)
                    .monospacedDigit()
            } else {
                part.font = .system(size: Self.unitSize * metric, weight: .semibold, design: .rounded)
                part.foregroundColor = .white.opacity(Self.unitOpacity)
            }
            text.append(part)
        }
        return text
    }
}

/// The trail's outline, faint, with the covered stretches over it, or firm
/// when there are none: a trail edited since the walk. A dot where it starts
/// and a ring where it ends. It has a thin casing rather than a shadow, which
/// reads as a smudge under a line this thin.
struct WalkShareRouteBox: View {
    let shape: WalkShareRouteShape
    let style: WalkShareBoxStyle
    let color: Color
    var casing = Color.black.opacity(WalkShareLineColor.darkCasingOpacity)
    let metric: CGFloat

    /// At a scale of 1.
    static let naturalSide: CGFloat = 150
    private static let lineWidth: CGFloat = 4.5
    static let casingWidth: CGFloat = 1.2
    /// The outline under the walked stretches.
    private static let outlineWidthShare: CGFloat = 0.6
    private static let outlineOpacity: CGFloat = 0.4
    /// Shares of the line's width and of the casing's.
    private static let markShare: CGFloat = 1.1
    private static let markRingShare: CGFloat = 1.25

    var body: some View {
        let side = Self.naturalSide * metric
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .frame(width: side, height: side)
        .modifier(WalkShareBacking(style: style, metric: metric))
        .accessibilityElement()
        .accessibilityLabel("Route")
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let line = Self.lineWidth * metric
        let edge = Self.casingWidth * metric
        // So a stroke along the edge of the square is not cut in half.
        let inset = line * 2
        let box = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        // One stroke of a subpath per run, so nothing is drawn across a pause
        // and the faint outline does not darken where its runs overlap.
        func drawn(_ point: CGPoint) -> CGPoint {
            CGPoint(x: box.minX + point.x * box.width, y: box.minY + point.y * box.height)
        }
        func path(_ lines: [[CGPoint]]) -> Path {
            Path { path in
                for points in lines {
                    path.addLines(points.map(drawn))
                }
            }
        }
        func draw(_ path: Path, opacity: CGFloat, width: CGFloat) {
            let cased = StrokeStyle(lineWidth: width + edge * 2, lineCap: .round, lineJoin: .round)
            let round = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(casing.opacity(opacity)), style: cased)
            context.stroke(path, with: .color(color.opacity(opacity)), style: round)
        }
        if shape.walked.isEmpty {
            draw(path(shape.trail), opacity: 1, width: line)
        } else {
            draw(path(shape.trail), opacity: Self.outlineOpacity, width: line * Self.outlineWidthShare)
            draw(path(shape.walked), opacity: 1, width: line)
        }
        guard let start = shape.trail.first?.first, let finish = shape.trail.last?.last else { return }
        let radius = line * Self.markShare
        let solid = Self.solid(casing, in: context.environment)
        func mark(at point: CGPoint, filled: Bool) {
            let center = drawn(point)
            let dot = Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            context.fill(dot, with: .color(filled ? color : solid))
            context.stroke(dot, with: .color(filled ? solid : color), lineWidth: edge * Self.markRingShare)
        }
        // A loop ends on its start, and one mark says both.
        if hypot(drawn(finish).x - drawn(start).x, drawn(finish).y - drawn(start).y) > radius * 2 {
            mark(at: finish, filled: false)
        }
        mark(at: start, filled: true)
    }

    /// `casing` made opaque: the picture must not show through the marks.
    /// `opacity(1)` would multiply what the casing has, and keep it.
    static func solid(_ casing: Color, in environment: EnvironmentValues) -> Color {
        var resolved = casing.resolve(in: environment)
        resolved.opacity = 1
        return Color(resolved)
    }
}

/// The trail's heights as a line over a faint fill, firm along the covered
/// stretches, or throughout when there are none.
struct WalkShareElevationBox: View {
    let shape: WalkShareElevationShape
    let style: WalkShareBoxStyle
    let color: Color
    var casing = Color.black.opacity(WalkShareLineColor.darkCasingOpacity)
    let metric: CGFloat

    /// At a scale of 1.
    static let naturalWidth: CGFloat = 176
    static let naturalHeight: CGFloat = 60
    private static let lineWidth: CGFloat = 3
    /// Kept above the highest point and under the lowest, in line widths, so
    /// the line's own thickness is not cut off.
    private static let headroom: CGFloat = 1.5
    private static let fillOpacity: CGFloat = 0.3
    private static let faintOpacity: CGFloat = 0.4
    private static let faintFillOpacity: CGFloat = 0.12

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .frame(width: Self.naturalWidth * metric, height: Self.naturalHeight * metric)
        .modifier(WalkShareBacking(style: style, metric: metric))
        .accessibilityElement()
        .accessibilityLabel("Elevation")
    }

    /// The ground under each of `runs`, down to `floor`: one closed shape a
    /// run.
    ///
    /// One list of points, because `addLines` begins a shape of its own: after
    /// a move to the floor, closing would draw back to the run's first point
    /// and leave a triangle.
    static func ground(under runs: [[CGPoint]], floor: CGFloat) -> Path {
        Path { path in
            for points in runs {
                guard let first = points.first, let last = points.last else { continue }
                path.addLines([CGPoint(x: first.x, y: floor)] + points + [CGPoint(x: last.x, y: floor)])
                path.closeSubpath()
            }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let line = Self.lineWidth * metric
        let edge = WalkShareRouteBox.casingWidth * metric
        let box = CGRect(origin: .zero, size: size).insetBy(dx: line, dy: line * Self.headroom)
        func drawn(_ point: CGPoint) -> CGPoint {
            CGPoint(x: box.minX + point.x * box.width, y: box.minY + point.y * box.height)
        }
        let profile = Path { path in
            for points in shape.profile {
                path.addLines(points.map(drawn))
            }
        }
        let ground = Self.ground(under: shape.profile.map { $0.map(drawn) }, floor: size.height)
        func paint(in context: GraphicsContext, fill: CGFloat, opacity: CGFloat) {
            let round = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
            let cased = StrokeStyle(lineWidth: line + edge * 2, lineCap: .round, lineJoin: .round)
            context.fill(ground, with: .color(color.opacity(fill)))
            context.stroke(profile, with: .color(casing.opacity(opacity)), style: cased)
            context.stroke(profile, with: .color(color.opacity(opacity)), style: round)
        }
        guard !shape.walked.isEmpty else {
            paint(in: context, fill: Self.fillOpacity, opacity: 1)
            return
        }
        paint(in: context, fill: Self.faintFillOpacity, opacity: Self.faintOpacity)
        var covered = context
        covered.clip(to: Path { path in
            for range in shape.walked {
                path.addRect(CGRect(
                    x: box.minX + range.lowerBound * box.width,
                    y: 0,
                    width: (range.upperBound - range.lowerBound) * box.width,
                    height: size.height
                ))
            }
        })
        paint(in: covered, fill: Self.fillOpacity, opacity: 1)
    }
}
