//
//  TrailWidgetAccessories.swift
//  OpenWidget
//
//  The Lock Screen half of the Trail widget: the circular, rectangular and
//  inline families.
//
//  No map, because an accessory family is drawn in a near-monochrome mode that
//  makes a gray smear of one, and no chips, because a glyph and a number legible
//  at 155 pt are not at 40. `TrailWidgetLayout` therefore has nothing to say here.
//
//  Each is one accessibility element. The circular one draws only a glyph or a
//  ring, both decoration, so without its label it would say nothing.
//

import Foundation
import OpenHikesShared
import SwiftUI
import WidgetKit

/// What the accessory families say. A recording comes first, as in
/// ``TrailWidgetEntry/init(date:snapshot:recordingSnapshot:)``, which clears
/// `snapshot` when there is one, so the order here only repeats the rule.
enum TrailWidgetAccessorySubject: Equatable {
    // In the linter's order. ``init(entry:)`` holds the precedence.
    case empty
    case recording(SharedRecordingSnapshot)
    case trail(SharedTrailSnapshot)
    /// Set to a trail the app has filed nothing for: ``TrailWidgetEmptyState``.
    case unloaded

    init(entry: TrailWidgetEntry) {
        if let recording = entry.recordingSnapshot {
            self = .recording(recording)
        } else if let snapshot = entry.snapshot {
            self = .trail(snapshot)
        } else {
            self = entry.isPinned ? .unloaded : .empty
        }
    }

    /// Drawn first and read first, as one property, so that a widget cannot show
    /// one trail's name and speak another's.
    var title: String {
        switch self {
        case .empty, .unloaded: String(localized: "OpenHikes")
        case let .recording(recording): recording.title
        case let .trail(trail): trail.title
        }
    }

    /// ``status`` as VoiceOver is given it, with the units in words.
    var spokenStatus: String {
        switch self {
        case .empty, .unloaded: status
        case let .recording(recording): recording.spokenStatusText()
        case let .trail(trail): trail.spokenStatusText()
        }
    }

    var status: String {
        switch self {
        case .empty: String(localized: "Select a trail")
        case let .recording(recording): recording.statusText
        case let .trail(trail): trail.statusText
        case .unloaded: String(localized: "Trail not loaded")
        }
    }
}

/// The round Lock Screen slot: a progress ring while there is progress to
/// report, and otherwise the app's glyph.
struct AccessoryCircularContent: View {
    let entry: TrailWidgetEntry

    private var subject: TrailWidgetAccessorySubject { TrailWidgetAccessorySubject(entry: entry) }

    /// Only a followed trail has a fraction: a recording has no known total.
    private var progress: Double? {
        guard case let .trail(trail) = subject else { return nil }
        return trail.progressFraction
    }

    var body: some View {
        dial
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(subject.title)
            .accessibilityValue(subject.spokenStatus)
    }

    @ViewBuilder private var dial: some View {
        if case let .trail(trail) = subject, let progress {
            Gauge(value: progress) {
                Image(systemName: "figure.hiking")
                    .accessibilityHidden(true)
            } currentValueLabel: {
                // The figure VoiceOver reads over this ring.
                Text(WidgetFormat.percent(progress))
            }
            // Explicit, because `DefaultGaugeStyle` is a *linear* bar on iOS, a
            // hairline across a 40 pt circle.
            .gaugeStyle(.accessoryCircular)
            .tint(trail.tint)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: glyphName)
                    .font(.title2)
                    .accessibilityHidden(true)
            }
        }
    }

    /// A paused recording reads as paused by shape, because an accessory family
    /// is drawn near-monochrome.
    private var glyphName: String {
        if case let .recording(recording) = subject, !recording.isCapturingFixes {
            return "pause.fill"
        }
        return "figure.hiking"
    }
}

/// The wide Lock Screen slot: the name, what is happening, and the progress
/// hairline the Home Screen families draw for a route with no heights.
struct AccessoryRectangularContent: View {
    let entry: TrailWidgetEntry

    private var subject: TrailWidgetAccessorySubject { TrailWidgetAccessorySubject(entry: entry) }

    private var progress: Double? {
        guard case let .trail(trail) = subject else { return nil }
        return trail.progressFraction
    }

    private var tint: Color {
        guard case let .trail(trail) = subject else { return .green }
        return trail.tint
    }

    private enum Metrics {
        static let spacing: Double = 2
        static let horizontalPadding: Double = 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.spacing) {
            Text(subject.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text(subject.status)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let progress {
                TrailWidgetProgressBar(fraction: progress, tint: tint, onMap: false)
            }
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subject.title)
        .accessibilityValue(subject.spokenStatus)
    }
}

/// The one-line slot above the clock. WidgetKit flattens this family to a
/// single string, so the text it draws is the text it speaks.
struct AccessoryInlineContent: View {
    let entry: TrailWidgetEntry

    var body: some View {
        let subject = TrailWidgetAccessorySubject(entry: entry)
        Text("\(subject.title) · \(subject.status)")
            .lineLimit(1)
    }
}
