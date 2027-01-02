//
//  HikeLiveActivityViews.swift
//  OpenWidget
//
//  The pieces the Live Activity's Lock Screen banner, Dynamic Island and Smart
//  Stack cell are assembled from. What they say is
//  ``HikeActivityPresentation``'s, which a test can read without rendering.
//
//  Each surface is one tap target and one accessibility element, so the pieces
//  hide themselves from VoiceOver. The buttons are the exception
//  (``HikeActivityControls``).
//

import AppIntents
import OpenHikesShared
import SwiftUI
import WidgetKit

/// How many stat chips each surface has room for, at the default text size. The
/// chips come most useful first, so a lower limit drops the least useful.
enum HikeActivityLayout {
    /// The Lock Screen banner is the full width of the display.
    static let lockScreenMetricLimit = 3
    /// The expanded island loses width to the sensor housing.
    static let expandedMetricLimit = 2
    /// See ``HikeActivitySmallView``.
    static let smallMetricLimit = 0

    static let progressBarPadding: Double = 2
    /// Keeps the first chip's glyph out of the corner the system cuts off the
    /// expanded island's bottom region.
    static let expandedBottomPadding: Double = 8
    /// How far a headline figure may shrink. Low enough that none truncates, on the
    /// narrowest phone and at the largest text: "123 km" and "12:34:56" beside a
    /// refused Resume's sentence.
    static let figureScaleFloor: Double = 0.5
    /// The same for a status in the title's place.
    static let statusScaleFloor: Double = 0.5
    /// The least of a title worth drawing beside a status, about five letters.
    static let leastTitleWidth: CGFloat = 40
    /// What a refusal's sentence has under the banner's buttons: a width that leaves
    /// the headline figures theirs, and as many lines as make the panel no taller.
    static let refusalWidth: CGFloat = 130
    static let refusalLineLimit = 3
    /// In the opened island it has one. The system draws nothing below 160 points,
    /// which at the largest text is where that line ends.
    static let expandedRefusalLineLimit = 1
    /// How far the sentence shrinks to be whole in those lines, in the languages it is
    /// longest in.
    static let refusalScaleFloor: Double = 0.5
}

/// The glyph, the title and the status, on one line: the banner has no height
/// left for a second, and a panel taller than the system allows is cut off.
struct HikeActivityHeader: View {
    let presentation: HikeActivityPresentation
    let tint: Color

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let statusLabel = presentation.statusLabel {
                ViewThatFits(in: .horizontal) {
                    titled
                    titled(idealWidth: HikeActivityLayout.leastTitleWidth)
                    untitled(statusLabel)
                    untitled(statusLabel).dynamicTypeSize(...tightTypeSize)
                }
            } else {
                titled
            }
        }
        .accessibilityHidden(true)
    }

    private var titled: some View { titled(idealWidth: nil) }

    /// - Parameter idealWidth: how little of the title is worth showing, or `nil`
    ///   for all of it.
    private func titled(idealWidth: CGFloat?) -> some View {
        HStack(spacing: 6) {
            glyph
            Text(presentation.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .frame(idealWidth: idealWidth, alignment: .leading)
            if let statusLabel = presentation.statusLabel {
                Text(statusLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.fill.tertiary, in: Capsule())
                    // The title gives way, or the status breaks into lines.
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
        }
    }

    /// What the largest type gives way to where the whole sentence does not fit:
    /// its end is the time, and cut off it says nothing.
    private var tightTypeSize: DynamicTypeSize {
        typeSize.isAccessibilitySize ? .xxxLarge : .large
    }

    private func untitled(_ statusLabel: String) -> some View {
        HStack(spacing: 6) {
            glyph
            Text(statusLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(HikeActivityLayout.statusScaleFloor)
            Spacer(minLength: 0)
        }
    }

    private var glyph: some View {
        Image(systemName: presentation.symbolName)
            .font(.caption)
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }
}

/// One large number over its caption, for both headline figures. Hidden from
/// VoiceOver, which would read a ticking clock as it changes: the element's value
/// has every figure as words.
struct HikeActivityFigure: View {
    let value: Text
    /// `nil` where the surface has no line to spare for it.
    let caption: String?
    var isTrailing = false

    var body: some View {
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: 0) {
            value
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(HikeActivityLayout.figureScaleFloor)
                // On the system's panels, and in no hosted render, a ticking clock
                // takes all the width it is offered and starts at its leading edge.
                .multilineTextAlignment(isTrailing ? .trailing : .leading)
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The second headline figure: a clock, a stopped clock or the distance left,
/// and nothing for a hiker who has lost the trail.
struct HikeActivitySecondaryFigure: View {
    let presentation: HikeActivityPresentation
    /// Whether the clock carries an *Elapsed* caption, as on the banner. The
    /// Smart Stack cell and the Dynamic Island have no line to spare for it.
    var captionsClock = false

    var body: some View {
        switch presentation.secondary {
        case .clock(let start):
            HikeActivityFigure(
                value: Text(countingUpFrom: start),
                caption: captionsClock ? String(localized: "Elapsed") : nil,
                isTrailing: true
            )
        case let .figure(value, caption):
            HikeActivityFigure(value: Text(value), caption: caption, isTrailing: true)
        case nil:
            EmptyView()
        }
    }
}

/// The stat chips side by side, as many as fit: one there is no room for is left
/// out, the least useful first, because the panel has no height for a second line
/// and a number cut short reads as another number.
struct HikeActivityMetricRow: View {
    let metrics: [TrailWidgetMetric]

    private enum Metrics {
        static let spacing: Double = 9
        static let glyphSpacing: Double = 2.5
    }

    var body: some View {
        if !metrics.isEmpty {
            ViewThatFits(in: .horizontal) {
                ForEach(metrics.indices.reversed(), id: \.self) { last in
                    chips(metrics[...last])
                }
                // The last choice is drawn whether it fits or not.
                Color.clear.frame(width: 0, height: 0)
            }
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private func chips(_ metrics: ArraySlice<TrailWidgetMetric>) -> some View {
        HStack(spacing: Metrics.spacing) {
            ForEach(metrics) { metric in
                TrailWidgetChip(
                    symbolName: metric.symbolName,
                    value: metric.value,
                    spacing: Metrics.glyphSpacing
                )
            }
        }
    }
}

/// The panel's pause and resume, its Stop, and what the last tap could not do.
///
/// Every surface keeps it outside its combined accessibility element, or
/// VoiceOver cannot press the buttons.
///
/// Only for a recording that is still going: a finished one is a result, and
/// a walk along a trail is paused and ended in the app. Why Stop is a link is in
/// `HikeActivityControlIntents.swift`.
struct HikeActivityControls: View {
    let subject: HikeActivityAttributes.Subject
    let state: HikeActivityAttributes.ContentState
    let tint: Color
    /// The opened island gives the sentence a line of its own: under the buttons it
    /// takes the width of the headline figures at either side.
    var saysRefusal = true

    var body: some View {
        if state.takesControls(for: subject) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    control
                    stop
                }
                if saysRefusal {
                    HikeActivityRefusal(
                        subject: subject,
                        state: state,
                        lineLimit: HikeActivityLayout.refusalLineLimit
                    )
                    .frame(maxWidth: HikeActivityLayout.refusalWidth, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var control: some View {
        if state.isPaused {
            Button(intent: ResumeHikeActivityIntent()) {
                Label("Resume", systemImage: "play.fill")
                    .labelStyle(.iconOnly)
            }
            .tint(tint)
        } else {
            Button(intent: PauseHikeActivityIntent()) {
                Label("Pause", systemImage: "pause.fill")
                    .labelStyle(.iconOnly)
            }
            .tint(tint)
        }
    }

    /// Red, as the app's own Stop is. A link takes a button's style only when
    /// asked to.
    @ViewBuilder private var stop: some View {
        if let url = TrailWidgetDeepLink.stopRecordingURL() {
            Link(destination: url) {
                Label("Stop", systemImage: "stop.fill")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .tint(.red)
        }
    }
}

/// What the last tap on one of the panel's buttons could not do. Drawn only with the
/// buttons, and outside the combined element as they are.
struct HikeActivityRefusal: View {
    let subject: HikeActivityAttributes.Subject
    let state: HikeActivityAttributes.ContentState
    let lineLimit: Int

    var body: some View {
        if state.takesControls(for: subject), let refusal = state.controlRefusal {
            Text(Self.wording(for: refusal))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(lineLimit)
                .minimumScaleFactor(HikeActivityLayout.refusalScaleFloor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What a refusal says. The payload carries the case and never the sentence,
    /// which would cost its 4 KB on every update.
    static func wording(for refusal: HikeActivityControlRefusal) -> LocalizedStringKey {
        switch refusal {
        case .needsPreciseLocation: "Turn on Precise Location in Settings to carry on."
        case .notRecording: "That hike isn’t recording anymore."
        case .failed: "OpenHikes couldn’t do that."
        }
    }
}

private extension HikeActivityAttributes.ContentState {
    func takesControls(for subject: HikeActivityAttributes.Subject) -> Bool {
        subject.isRecording && runState != .finished
    }
}

/// The full-width Lock Screen banner.
struct HikeActivityLockScreenView: View {
    let attributes: HikeActivityAttributes
    let state: HikeActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            HikeActivitySummary(
                presentation: attributes.presentation(
                    for: state,
                    isStale: isStale,
                    metricLimit: HikeActivityLayout.lockScreenMetricLimit
                ),
                tint: attributes.tint
            )
            // Laid out in its own height, the lines share it a hair short, and a
            // figure that may shrink to its width shrinks to that.
            .fixedSize(horizontal: false, vertical: true)
            HikeActivityControls(
                subject: attributes.subject,
                state: state,
                tint: attributes.tint
            )
        }
        .padding(.horizontal, 4)
    }
}

/// Everything the activity says on the banner and in the Smart Stack's cell, as
/// one element, with the banner's buttons beside it.
struct HikeActivitySummary: View {
    let presentation: HikeActivityPresentation
    let tint: Color
    /// The Smart Stack's cell: closer together, with no caption under the clock.
    var isSmall = false

    var body: some View {
        VStack(alignment: .leading, spacing: isSmall ? 4 : 8) {
            HikeActivityHeader(presentation: presentation, tint: tint)

            HStack(alignment: .firstTextBaseline) {
                HikeActivityFigure(
                    value: Text(presentation.primaryValue),
                    caption: presentation.primaryCaption
                )
                Spacer(minLength: isSmall ? 8 : 12)
                HikeActivitySecondaryFigure(presentation: presentation, captionsClock: !isSmall)
            }

            if let progress = presentation.progress {
                TrailWidgetProgressBar(fraction: progress, tint: tint, onMap: false)
                    .padding(.vertical, isSmall ? 0 : HikeActivityLayout.progressBarPadding)
            }

            HikeActivityMetricRow(metrics: presentation.metrics)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.accessibilityLabel)
        .accessibilityValue(presentation.accessibilityValue.text)
    }
}

/// The foot of the opened island: the trail's name, its status, its progress and the
/// chips, over what the last tap could not do.
struct HikeActivityExpandedBottom: View {
    let presentation: HikeActivityPresentation
    let attributes: HikeActivityAttributes
    let state: HikeActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            said
            HikeActivityRefusal(
                subject: attributes.subject,
                state: state,
                lineLimit: HikeActivityLayout.expandedRefusalLineLimit
            )
        }
        .padding(.bottom, HikeActivityLayout.expandedBottomPadding)
    }

    /// The one part of the island that speaks, with the figures at the top of it: they
    /// are read as one element, so the label and the value are attached here.
    private var said: some View {
        VStack(alignment: .leading, spacing: 6) {
            HikeActivityHeader(presentation: presentation, tint: attributes.tint)
            if let progress = presentation.progress {
                TrailWidgetProgressBar(fraction: progress, tint: attributes.tint, onMap: false)
            }
            HikeActivityMetricRow(metrics: presentation.metrics)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.accessibilityLabel)
        .accessibilityValue(presentation.accessibilityValue.text)
    }
}

/// Which layout the activity's content draws: `.small` on the paired watch's
/// Smart Stack, and the banner everywhere else. A view, because
/// `activityFamily` is an environment value and the `ActivityConfiguration`
/// closure cannot read one.
struct HikeActivityContentView: View {
    let attributes: HikeActivityAttributes
    let state: HikeActivityAttributes.ContentState
    let isStale: Bool

    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            HikeActivitySmallView(attributes: attributes, state: state, isStale: isStale)
        } else {
            HikeActivityLockScreenView(attributes: attributes, state: state, isStale: isStale)
                .padding()
        }
    }
}

/// The activity on a paired Apple Watch: the title row, the two headline
/// figures, and a followed trail's progress.
///
/// No chips, because the cell is three short lines. No buttons, because the
/// watch app's Record screen drives the phone's recording, and one here would
/// be too small to hit in a glove. No padding, because the Smart Stack adds the
/// system's content margins.
struct HikeActivitySmallView: View {
    let attributes: HikeActivityAttributes
    let state: HikeActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HikeActivitySummary(
            presentation: attributes.presentation(
                for: state,
                isStale: isStale,
                metricLimit: HikeActivityLayout.smallMetricLimit
            ),
            tint: attributes.tint,
            isSmall: true
        )
    }
}
