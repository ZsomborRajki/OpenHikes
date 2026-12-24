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

/// What the accessory families say.
extension TrailWidgetEntry.Subject {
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

    /// Only a followed trail has a fraction: a recording has no known total.
    var progress: (fraction: Double, tint: Color)? {
        guard case let .trail(trail) = self, let fraction = trail.progressFraction else { return nil }
        return (fraction, trail.tint)
    }
}

/// The round Lock Screen slot: a progress ring while there is progress to
/// report, and otherwise the app's glyph.
struct AccessoryCircularContent: View {
    let subject: TrailWidgetEntry.Subject

    var body: some View {
        dial
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(subject.title)
            .accessibilityValue(subject.spokenStatus)
    }

    @ViewBuilder private var dial: some View {
        if let progress = subject.progress {
            Gauge(value: progress.fraction) {
                Image(systemName: "figure.hiking")
                    .accessibilityHidden(true)
            } currentValueLabel: {
                // The figure VoiceOver reads over this ring.
                Text(WidgetFormat.percent(progress.fraction))
            }
            // Explicit, because `DefaultGaugeStyle` is a *linear* bar on iOS, a
            // hairline across a 40 pt circle.
            .gaugeStyle(.accessoryCircular)
            .tint(progress.tint)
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
    let subject: TrailWidgetEntry.Subject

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
            if let progress = subject.progress {
                TrailWidgetProgressBar(fraction: progress.fraction, tint: progress.tint, onMap: false)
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
    let subject: TrailWidgetEntry.Subject

    var body: some View {
        Text("\(subject.title) · \(subject.status)")
            .lineLimit(1)
    }
}
