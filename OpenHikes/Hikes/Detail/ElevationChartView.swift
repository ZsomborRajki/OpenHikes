//
//  ElevationChartView.swift
//  OpenHikes
//
//  The interactive elevation graph. Its readout stands over it
//  (``ElevationChartReadout``), so that nothing covers the stretch a finger is
//  on.
//
//  What moves is drawn apart from what does not. ``ElevationChartPlot`` draws
//  the area, the line, the pause rules and the axes, and is nearly all of the
//  cost: a pass lays out every sample twice, and neither `AreaPlot`/`LinePlot`
//  nor a plainer interpolation made it cheaper. ``ElevationChartMarks`` draws
//  the rule and the two positions in charts laid over it, and takes the finger
//  too, because a chart that carries a selection is laid out again on every
//  drag event whatever its own body does. Over one drag, a single chart's
//  display took fifty times as long.
//
//  Nothing on a scrub's path runs ``ElevationChartView``'s body: the selection
//  is the marks' own (``ElevationScrubSelection``), and what the graph speaks
//  is read in a modifier (``ElevationChartSpokenPosition``).
//

import Charts
import OpenHikesData
import SwiftUI

struct ElevationChartView: View, Equatable {
    let profile: RouteProfile
    let tint: Color
    /// Drawn in place of `tint` where the map has colours of its own: see
    /// ``ElevationChartShade``.
    var shades: [ElevationChartShade] = []
    /// What one walk covered, in place of ``shades``: see
    /// ``ElevationChartCoverage``. `nil` on every graph but a walk's.
    var coverage: ElevationChartCoverage?
    /// See ``TrackerState``.
    let tracker: TrackerState
    /// Off where the screen lists the lowest and the highest beside the graph.
    var showsExtremes = true
    var onScrub: (Double) -> Void
    /// The start and the end of a drag, which holds auto-follow off the
    /// tracker.
    var onScrubbingChanged: (Bool) -> Void = { _ in /* no-op default */ }

    /// Read by ``ElevationChartRoom`` too, which stands in for both.
    static let chartHeight: CGFloat = 160
    static let readoutSpacing: CGFloat = 6
    /// See ``elevationDomain(_:)``.
    static let minimumSpanMeters: Double = 100
    /// Keeps the line off the plot's edge.
    static let domainPaddingFraction: Double = 0.1
    /// How many VoiceOver swipes cross the whole trail.
    private static let accessibilityScrubSteps: Double = 20

    // The tracker is left out: always one instance, it is followed through
    // Observation. The samples are compared in full, because two trails can
    // have as many, and `RouteProfile.plottedSampleBudget` bounds the work.
    // The pauses beside them, because they are drawn and are not in the
    // samples.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tint == rhs.tint
            && lhs.shades == rhs.shades
            && lhs.coverage == rhs.coverage
            && lhs.showsExtremes == rhs.showsExtremes
            && lhs.profile.samples == rhs.profile.samples
            && lhs.profile.pauseDistances == rhs.profile.pauseDistances
    }

    var body: some View {
        // Reads nothing of the tracker, so neither a scrub step nor a fix runs
        // it.
        VStack(alignment: .leading, spacing: Self.readoutSpacing) {
            ElevationChartReadout(profile: profile, tracker: tracker, showsExtremes: showsExtremes)
            graph
        }
    }

    /// Inlined into the body, and no boundary.
    private var graph: some View {
        ElevationChartPlot(
            profile: profile,
            tint: tint,
            shades: shades,
            coverage: coverage,
            domain: Self.elevationDomain(profile),
            tracker: tracker,
            onScrub: onScrub,
            onScrubbingChanged: onScrubbingChanged
        )
        .equatable()
        .frame(height: Self.chartHeight)
        // The graph has no leaf for VoiceOver, so it is one adjustable
        // element. This replaces the subtree it wraps, identifiers included,
        // so everything below comes after it.
        .accessibilityElement()
        // UI automation taps and scrubs the plot by coordinate.
        .accessibilityIdentifier("elevation-chart")
        .accessibilityLabel("Elevation profile")
        .modifier(ElevationChartSpokenPosition(profile: profile, tracker: tracker, coverage: coverage))
        // Reads the tracker inside the action, not in this body.
        .accessibilityAdjustableAction { direction in
            guard let distance = adjustedDistance(direction) else { return }
            onScrub(distance)
        }
    }

    // MARK: Accessibility

    /// `nil` at an end of the trail, so VoiceOver plays its "no more" tone.
    private func adjustedDistance(
        _ direction: AccessibilityAdjustmentDirection
    ) -> Double? {
        let total = profile.samples.last?.distanceMeters ?? 0
        guard total > 0 else { return nil }
        let step = total / Double(Self.accessibilityScrubSteps)
        let current = tracker.trackerDistance
        let next = switch direction {
        case .increment: current + step
        case .decrement: current - step
        @unknown default: current
        }
        let clamped = min(max(next, 0), total)
        return clamped == current ? nil : clamped
    }

    /// Two heights at least: one is a point, and gets the placeholder.
    nonisolated static func draws(_ profile: RouteProfile) -> Bool {
        profile.samples.count > 1
    }

    /// The heights the trail reaches and a margin either side, so the profile
    /// fills the plot whatever the trail's length.
    ///
    /// Never less than ``minimumSpanMeters``, or a level trail's thirty
    /// metres, mostly noise in the heights, would be drawn as a mountain
    /// range.
    static func elevationDomain(_ profile: RouteProfile) -> ClosedRange<Double> {
        guard let range = profile.elevationRange else { return 0...1 }
        let span = max(range.upperBound - range.lowerBound, minimumSpanMeters)
        let padding = span * domainPaddingFraction
        let mid = (range.lowerBound + range.upperBound) / 2
        return (mid - span / 2 - padding)...(mid + span / 2 + padding)
    }
}

// MARK: - What it speaks

/// What VoiceOver reads off the graph: the point under the tracker. A modifier
/// because it reads the tracker, and is a boundary for that read. Applied
/// after `.accessibilityElement()`, so the value lands on that element.
struct ElevationChartSpokenPosition: ViewModifier {
    let profile: RouteProfile
    let tracker: TrackerState
    var coverage: ElevationChartCoverage?

    func body(content: Content) -> some View {
        content.accessibilityValue(
            Self.description(
                of: profile.sample(atDistance: tracker.trackerDistance),
                in: profile,
                coverage: coverage
            )
        )
    }

    /// In wide units ("535 meters"), because it is spoken. A walk's graph also
    /// says whether the walk covered that point, which it otherwise shows in
    /// colour alone.
    static func description(
        of sample: ElevationSample?,
        in profile: RouteProfile,
        coverage: ElevationChartCoverage? = nil
    ) -> String {
        guard let sample else { return String(localized: "No elevation data") }
        let position = position(of: sample, in: profile)
        guard let coverage else { return position }
        let state = coverage.covers(sample.distanceMeters)
            ? String(localized: "walk.graph.hiked", defaultValue: "Hiked")
            : String(localized: "walk.graph.notHiked", defaultValue: "Not hiked")
        return String(localized: "\(position), \(state)")
    }

    private static func position(of sample: ElevationSample, in profile: RouteProfile) -> String {
        let elevation = HikeFormat.spokenElevation(sample.elevation)
        let distance = Measurement(
            value: sample.distanceMeters,
            unit: UnitLength.meters
        ).formatted(.measurement(width: .wide, usage: .road))
        guard let fraction = profile.fractionComplete(atDistance: sample.distanceMeters) else {
            return String(localized: "\(elevation) at \(distance)")
        }
        let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "\(elevation) at \(distance), \(percent) along the trail")
    }
}

// MARK: - What stays put

/// The area, the line, the pause rules and the axes. The tracker and the
/// callbacks are only passed on to ``ElevationChartMarks``.
///
/// **Nothing here may be tied to the selection.** Swift Charts lays a chart
/// out again whenever the selection it carries changes, and a `Binding` held
/// as a property re-runs its holder on every write.
struct ElevationChartPlot: View, Equatable {
    let profile: RouteProfile
    let tint: Color
    let shades: [ElevationChartShade]
    var coverage: ElevationChartCoverage?
    let domain: ClosedRange<Double>
    let tracker: TrackerState
    let onScrub: (Double) -> Void
    let onScrubbingChanged: (Bool) -> Void

    /// The bottom stop is a baseline, not a fade to nothing, which cannot be
    /// read over map tiles.
    private static let areaGradientTopOpacity: Double = 0.45
    private static let areaGradientBottomOpacity: Double = 0.14
    /// Faint, so the line over it is what is read.
    private static let shadedAreaOpacity: Double = 0.3
    private static let lineWidth: CGFloat = 2
    /// Tells the line's series from its casing's. Nobody reads it, so it is in
    /// no catalog.
    private static let layer = Text(verbatim: "layer")
    /// Heavier, and over a casing: the scale ends in burgundy and black, which
    /// a dark sheet swallows, and begins in a yellow a light one does.
    private static let shadedLineWidth: CGFloat = 2.5
    private static let casingWidth: CGFloat = 4.5
    private static let casingOpacity: Double = 0.3
    /// Reads on a light sheet and on a dark one.
    private static let mutedColor = Color.gray
    /// Fainter than a hiked stretch, because a hike can be given this same
    /// gray in *Route Style*.
    private static let mutedLineOpacity: Double = 0.55
    private static let mutedAreaOpacity: Double = 0.12
    /// The plot is short, and the readout gives the heights that matter.
    private static let elevationTickCount = 3
    /// Fainter than the scrub rule, so as not to compete with the profile.
    private static let pauseRuleOpacity: Double = 0.35
    /// Dotted, to tell it from the dashed scrub rule.
    private static let pauseRuleDash: [CGFloat] = [2, 4]

    /// The x-scale all three charts share, from the start to the last plotted
    /// sample.
    ///
    /// - Parameter reachingRouteEnd: To the end of the route instead, for a
    ///   walk's graph. Its share is of the whole trail, so where the last
    ///   points carry no height the graph must not end early.
    static func distanceDomain(of profile: RouteProfile, reachingRouteEnd: Bool = false) -> ClosedRange<Double> {
        let lastHeight = profile.samples.last?.distanceMeters ?? 1
        return 0...(reachingRouteEnd ? max(lastHeight, profile.totalDistanceMeters) : lastHeight)
    }

    // What this body draws, compared as ``ElevationChartView/==(_:_:)``
    // compares it. A skipped pass keeps the callbacks it was last handed,
    // which call the same parent.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tint == rhs.tint
            && lhs.shades == rhs.shades
            && lhs.coverage == rhs.coverage
            && lhs.domain == rhs.domain
            && lhs.profile.samples == rhs.profile.samples
            && lhs.profile.pauseDistances == rhs.profile.pauseDistances
    }

    var body: some View {
        // No surface behind the plot, on purpose: a card in the middle of a
        // glass sheet reads as stuck on top of it.
        let distances = Self.distanceDomain(of: profile, reachingRouteEnd: coverage != nil)
        let length = distances.upperBound
        let bands = coverage?.bands(over: length) ?? ElevationChartShade.bands(of: shades, over: length)
        Chart {
            routeMarks(bands: bands)
            pauseMarks()
        }
        .chartXScale(domain: distances)
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let meters = value.as(Double.self) {
                        Text(Measurement(value: meters, unit: UnitLength.meters)
                            .formatted(.measurement(width: .abbreviated, usage: .road)))
                    }
                }
            }
        }
        // In the reader's own unit over a scale in metres, so a US tick lands
        // on 1,640 ft and not on a round figure.
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: Self.elevationTickCount)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let meters = value.as(Double.self) {
                        Text(HikeFormat.elevation(meters))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            // Only the settled frame is handed on, never the proxy: see
            // ``ElevationChartMarks/==(_:_:)``.
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    ElevationChartMarks(
                        plot: ElevationChartMarks.settled(geometry[plotFrame]),
                        profile: profile,
                        tint: tint,
                        domain: domain,
                        distances: distances,
                        tracker: tracker,
                        onScrub: onScrub,
                        onScrubbingChanged: onScrubbingChanged
                    )
                    .equatable()
                }
            }
        }
    }

    /// The style goes on each `ForEach`, not on the marks in it: on a mark it
    /// is evaluated for every sample, a `LinearGradient` each time.
    ///
    /// In the map's colours the line is one series under one gradient, whose
    /// shares are the stretches' own
    /// (``ElevationChartShade/bands(of:over:)``), over a casing.
    ///
    /// `alignsMarkStylesWithPlotArea` lays that gradient across the plot.
    /// Without it Swift Charts lays it across the mark's bounds, which begin
    /// late where the first points carry no height, and every colour is drawn
    /// too far along. The hike's own fill stays on the mark's bounds, to fade
    /// from the profile's highest point.
    @ChartContentBuilder
    private func routeMarks(bands: [ElevationChartShade.Band]) -> some ChartContent {
        ForEach(profile.samples) { sample in
            AreaMark(
                x: .value("Distance", sample.distanceMeters),
                yStart: .value("Base", domain.lowerBound),
                yEnd: .value("Elevation", sample.elevation)
            )
        }
        .interpolationMethod(.catmullRom)
        .foregroundStyle(areaStyle(bands: bands))
        .alignsMarkStylesWithPlotArea(!bands.isEmpty)
        if coverage == nil, !bands.isEmpty {
            ForEach(profile.samples) { sample in
                LineMark(
                    x: .value("Distance", sample.distanceMeters),
                    y: .value("Elevation", sample.elevation),
                    series: .value(Self.layer, "casing")
                )
            }
            .interpolationMethod(.catmullRom)
            .foregroundStyle(.primary.opacity(Self.casingOpacity))
            .lineStyle(StrokeStyle(lineWidth: Self.casingWidth, lineCap: .round, lineJoin: .round))
        }
        ForEach(profile.samples) { sample in
            LineMark(
                x: .value("Distance", sample.distanceMeters),
                y: .value("Elevation", sample.elevation),
                series: .value(Self.layer, "line")
            )
        }
        .interpolationMethod(.catmullRom)
        .foregroundStyle(
            bands.isEmpty
                ? AnyShapeStyle(tint)
                : AnyShapeStyle(
                    Self.gradient(across: bands, tint: tint, opacity: 1, mutedOpacity: Self.mutedLineOpacity)
                )
        )
        .alignsMarkStylesWithPlotArea(!bands.isEmpty)
        .lineStyle(
            StrokeStyle(
                lineWidth: bands.isEmpty ? Self.lineWidth : Self.shadedLineWidth,
                lineCap: .round,
                lineJoin: .round
            )
        )
    }

    private func areaStyle(bands: [ElevationChartShade.Band]) -> AnyShapeStyle {
        guard bands.isEmpty else {
            return AnyShapeStyle(
                Self.gradient(
                    across: bands,
                    tint: tint,
                    opacity: Self.shadedAreaOpacity,
                    mutedOpacity: Self.mutedAreaOpacity
                )
            )
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [tint.opacity(Self.areaGradientTopOpacity), tint.opacity(Self.areaGradientBottomOpacity)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    /// Each band is one colour from edge to edge, so two that meet do not
    /// blend.
    private static func gradient(
        across bands: [ElevationChartShade.Band],
        tint: Color,
        opacity: Double,
        mutedOpacity: Double
    ) -> LinearGradient {
        LinearGradient(
            stops: bands.flatMap { band in
                let color = switch band.fill {
                case .shade(let shade): shade.color.opacity(opacity)
                case .tint: tint.opacity(opacity)
                case .muted: mutedColor.opacity(mutedOpacity)
                }
                return [
                    Gradient.Stop(color: color, location: band.fractions.lowerBound),
                    Gradient.Stop(color: color, location: band.fractions.upperBound),
                ]
            },
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    /// A rule where the hiker paused. The paused leg is no distance (see
    /// ``RouteBoundary``), so the line steps there from one height to the
    /// next, and the rule says why.
    @ChartContentBuilder
    private func pauseMarks() -> some ChartContent {
        ForEach(profile.pauseDistances, id: \.self) { distance in
            RuleMark(x: .value("Distance", distance))
                .foregroundStyle(.secondary.opacity(Self.pauseRuleOpacity))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: Self.pauseRuleDash))
        }
    }
}

/// The finger's selection, held where no view above the marks can come to
/// depend on it: ``ElevationChartMarks`` keeps it in a `@State` that is never
/// reassigned.
///
/// - ``distance`` answers the touch chart's binding. Observation ignores it,
///   or Swift Charts' own display, which reads it, is tied to every write.
/// - ``handedOn`` is the same value, tracked, and read by
///   ``ElevationScrubRelay`` alone, whose `onChange(of:)` moves the tracker.
///   Moved from the binding's setter instead, outside any update, the tracker
///   doubles Swift Charts' display passes.
@Observable
final class ElevationScrubSelection {
    @ObservationIgnored private(set) var distance: Double?
    private(set) var handedOn: Double?

    /// `@Observable` drops a write of the value already there, so the relay
    /// hears each selection once.
    func select(_ distance: Double?) {
        self.distance = distance
        handedOn = distance
    }
}

/// Hands the selection on to the parent. A view of its own, because an
/// `onChange(of:)` makes what it watches an input of the view that applies it:
/// here that costs a view that draws nothing, on the marks a second pass per
/// drag event.
private struct ElevationScrubRelay: View {
    let scrub: ElevationScrubSelection
    let onScrub: (Double) -> Void
    let onScrubbingChanged: (Bool) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: scrub.handedOn) { _, distance in
                // On release the tracker stays where it was put.
                onScrubbingChanged(distance != nil)
                guard let distance else { return }
                onScrub(distance)
            }
    }
}

// MARK: - What moves

/// What moves on the graph, and the finger that moves it, as two charts over
/// ``ElevationChartPlot``. Runs on every scrub step and every fix, and is
/// cheap because neither chart has a series to lay out.
///
/// **The drawn chart** covers the plot's whole frame with its scales padded
/// onto the plot area, so a point at either end of the trail is drawn whole.
/// The scrub rule spans the y-domain explicitly, or it would run on through
/// the x-axis labels.
///
/// **The touch chart** covers exactly the plot area, with the same x-domain,
/// so it selects what the plot would and leaves the axis labels to the sheet's
/// scroll.
struct ElevationChartMarks: View, Equatable {
    /// In this view's own space, as ``settled(_:)`` hands it on.
    let plot: CGRect
    let profile: RouteProfile
    let tint: Color
    let domain: ClosedRange<Double>
    /// The plot's own: see
    /// ``ElevationChartPlot/distanceDomain(of:reachingRouteEnd:)``.
    let distances: ClosedRange<Double>
    let tracker: TrackerState
    let onScrub: (Double) -> Void
    let onScrubbingChanged: (Bool) -> Void

    /// Never reassigned, so it never invalidates.
    @State private var scrub = ElevationScrubSelection()

    /// `@GestureState`, because SwiftUI resets it when a gesture is cancelled
    /// too, where `onEnded` is not delivered. A selection left standing reads
    /// as a scrub that never ended, and keeps auto-follow off the tracker and
    /// the map's pin for the life of the screen.
    @GestureState private var isTouchingChart = false

    private static let ruleOpacity: Double = 0.4
    /// The live position's white halo and blue centre.
    private static let liveHaloSymbolSize: CGFloat = 170
    private static let liveFillSymbolSize: CGFloat = 110
    /// A 1024th of a point. A power of two, so only the rounding changes the
    /// value.
    private static let plotFrameSteps: CGFloat = 1024

    /// A plot area's frame without the noise of reading it. While the chart is
    /// scaled on screen, as during a sheet drag, `geometry[plotFrame]` differs
    /// in its last bits on every frame for a plot area that has not moved.
    ///
    /// Rounded, not compared within a tolerance: a tolerance is not
    /// transitive, and moves too small to count would add up unseen.
    static func settled(_ frame: CGRect) -> CGRect {
        func settled(_ value: CGFloat) -> CGFloat {
            (value * plotFrameSteps).rounded() / plotFrameSteps
        }
        return CGRect(
            x: settled(frame.origin.x),
            y: settled(frame.origin.y),
            width: settled(frame.width),
            height: settled(frame.height)
        )
    }

    // Compared as ``ElevationChartPlot`` compares its own. The plot area is a
    // frame and not the `ChartProxy` it is read from: Swift Charts makes a
    // new, unequal proxy whenever the chart moves on screen, and the marks
    // would run on every frame of a scroll.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.plot == rhs.plot
            && lhs.tint == rhs.tint
            && lhs.domain == rhs.domain
            && lhs.distances == rhs.distances
            && lhs.profile.samples == rhs.profile.samples
    }

    var body: some View {
        let trackerSample = profile.sample(atDistance: tracker.trackerDistance)
        let liveSample = tracker.liveTrackerDistance.flatMap { profile.sample(atDistance: $0) }
        let selection = Binding(
            get: { scrub.distance },
            set: { scrub.select($0) }
        )
        GeometryReader { geometry in
            drawnChart(tracker: trackerSample, live: liveSample, size: geometry.size)
            touchChart(selection: selection)
                .frame(width: plot.width, height: plot.height)
                .position(x: plot.midX, y: plot.midY)
        }
        // Catches a cancelled gesture: see ``isTouchingChart``.
        .onChange(of: isTouchingChart) { _, touching in
            guard !touching else { return }
            selection.wrappedValue = nil
        }
        .background {
            ElevationScrubRelay(scrub: scrub, onScrub: onScrub, onScrubbingChanged: onScrubbingChanged)
        }
    }

    private func drawnChart(
        tracker trackerSample: ElevationSample?,
        live liveSample: ElevationSample?,
        size: CGSize
    ) -> some View {
        Chart {
            trackerMarks(sample: trackerSample)
            liveMarks(sample: liveSample)
        }
        .chartXScale(
            domain: distances,
            range: .plotDimension(startPadding: plot.minX, endPadding: size.width - plot.maxX)
        )
        .chartYScale(
            domain: domain,
            range: .plotDimension(startPadding: size.height - plot.maxY, endPadding: plot.minY)
        )
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .allowsHitTesting(false)
    }

    /// Empty data, not an empty builder: `Chart {}` needs the iOS 27 SDK, and
    /// CodeQL builds with an older one (*CI* in `AGENTS.md`).
    private func touchChart(selection: Binding<Double?>) -> some View {
        Chart([ElevationSample]()) { sample in
            PointMark(
                x: .value("Distance", sample.distanceMeters),
                y: .value("Elevation", sample.elevation)
            )
        }
        .chartXSelection(value: selection)
        // Swift Charts' own selection gesture resolves nothing in the first
        // tenth of a second, so a brisk tap would select nothing.
        .chartGesture { chart in
            DragGesture(minimumDistance: 0)
                .updating($isTouchingChart) { _, touching, _ in touching = true }
                .onChanged { chart.selectXValue(at: $0.location.x) }
                // A cancelled gesture never arrives here: see
                // ``isTouchingChart``.
                .onEnded { _ in selection.wrappedValue = nil }
        }
        .chartXScale(domain: distances)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }

    @ChartContentBuilder
    private func trackerMarks(sample: ElevationSample?) -> some ChartContent {
        if let sample {
            RuleMark(
                x: .value("Distance", sample.distanceMeters),
                yStart: .value("Elevation", domain.lowerBound),
                yEnd: .value("Elevation", domain.upperBound)
            )
            .foregroundStyle(.secondary.opacity(Self.ruleOpacity))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
            PointMark(
                x: .value("Distance", sample.distanceMeters),
                y: .value("Elevation", sample.elevation)
            )
            .foregroundStyle(tint)
            .symbolSize(90)
        }
    }

    @ChartContentBuilder
    private func liveMarks(sample: ElevationSample?) -> some ChartContent {
        // Declared last, to draw over the tracker where the two meet.
        if let sample {
            PointMark(
                x: .value("Distance", sample.distanceMeters),
                y: .value("Elevation", sample.elevation)
            )
            .foregroundStyle(.white)
            .symbolSize(Self.liveHaloSymbolSize)
            PointMark(
                x: .value("Distance", sample.distanceMeters),
                y: .value("Elevation", sample.elevation)
            )
            .foregroundStyle(.blue)
            .symbolSize(Self.liveFillSymbolSize)
        }
    }
}

// MARK: - Empty state

/// What stands in for the graph on a hike with no elevations. Its tint is read
/// by the wrapper, ``HikeElevationPlaceholder``.
struct ElevationPlaceholderView: View {
    private static let tintOpacity = 0.12
    private static let height: CGFloat = 180
    private static let cornerRadius: CGFloat = 16

    let tint: Color
    let message: LocalizedStringKey

    var body: some View {
        ZStack {
            // A surface under the tint, which over a clear sheet would be a
            // wash over the map: see ``Color/contentSurface``.
            RoundedRectangle(cornerRadius: Self.cornerRadius)
                .fill(Color.contentSurface)
            RoundedRectangle(cornerRadius: Self.cornerRadius)
                .fill(tint.opacity(Self.tintOpacity))
            VStack(spacing: 8) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.largeTitle)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal)
        }
        .frame(height: Self.height)
    }
}
