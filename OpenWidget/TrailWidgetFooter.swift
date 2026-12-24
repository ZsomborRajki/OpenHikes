//
//  TrailWidgetFooter.swift
//  OpenWidget
//
//  The Trail widget's bottom line, drawn only while something is happening.
//
//  | Subject              | Leading                 | Trailing                    |
//  |----------------------|-------------------------|-----------------------------|
//  | A walk along a trail | time left, or distance  | when it arrives             |
//  | A follow, no walk    | distance left           | nothing                     |
//  | A recording          | the clock               | the chip the header cut off |
//
//  **The clock is the one thing here that moves.** WidgetKit redraws a recording
//  every twenty minutes at best, and the system ticks `Text(timerInterval:)`
//  between two of them at no cost to the budget. It runs through a pause, and the
//  arrival goes once it has passed, for the reasons in `TrailStatsPresentation`.
//  A time left goes with its arrival, and the line says the distance instead.
//
//  **The trailing chip is the header's overflow**: the small size's header has
//  room for two of a recording's three chips.
//

import Foundation
import OpenHikesShared
import SwiftUI

nonisolated struct TrailWidgetFooter: Equatable {
    /// What the line leads with.
    enum Lead: Equatable {
        /// A clock the system ticks on from `start`, costing no reload.
        case clock(start: Date)
        case text(String)
    }

    /// When a walk arrives, in the two lengths the line has room for.
    struct Arrival: Equatable {
        /// "arrive about 16:40".
        let words: String
        /// "16:40", beside a flag.
        let time: String
    }

    let lead: Lead
    /// Whether a pause glyph stands before ``lead``: a walk that is paused.
    /// A recording says so in its top line instead.
    let isPaused: Bool
    let arrival: Arrival?
    /// A chip the header had no room for.
    let metric: TrailWidgetMetric?
    /// What VoiceOver hears for this line, leaving out what the widget's
    /// status already says, and ``metric``, which is spoken with the chips.
    let spoken: [WidgetSpokenValue.Part]
}

nonisolated extension TrailWidgetFooter {
    /// `nil` with nobody on the trail, and where a walk has nothing to say
    /// that the chips above do not.
    ///
    /// - Parameter now: the entry's date, which an arrival has to be after
    ///   to be worth stating, and the time left with it.
    init?(trail snapshot: SharedTrailSnapshot, now: Date, locale: Locale = .current) {
        guard snapshot.isUnderWay else { return nil }
        let walk = snapshot.walk
        isPaused = walk?.state == .paused
        metric = nil

        let timeLeft = TrailWidgetMetric.timeLeft(seconds: snapshot.secondsLeft(asOf: now))?.value
        let remaining = snapshot.remainingDistanceMeters.map { WidgetFormat.length(meters: $0, locale: locale) }
        guard let left = timeLeft ?? remaining else { return nil }
        let leadText = WalkWords.left(left)
        let arrives = snapshot.arrival.flatMap { $0 > now ? $0 : nil }

        lead = .text(leadText)
        arrival = arrives.map { date in
            Arrival(
                words: WalkWords.arrival(date, locale: locale),
                time: WalkWords.clockTime(date, locale: locale)
            )
        }
        // The distance left is in the status the widget speaks already
        // (`SharedTrailSnapshot.spokenProgressStatusText(locale:)`). The time is not.
        spoken = [timeLeft == nil ? nil : leadText, arrival?.words].compactMap { $0.map { .words($0) } }
    }

    /// - Parameter shown: how many of the recording's chips the header
    ///   draws: ``TrailWidgetLayout/metricLimit``.
    init(recording snapshot: SharedRecordingSnapshot, shown: Int, locale: Locale = .current) {
        let elapsed = TrailWidgetMetric(kind: .elapsed, value: WidgetFormat.duration(seconds: snapshot.recordedSeconds))
        lead = .clock(start: snapshot.clockStart)
        isPaused = false
        arrival = nil
        metric = snapshot.metrics(limit: shown + 1, locale: locale).dropFirst(shown).first
        // The clock that is drawn, which goes on counting for VoiceOver too.
        spoken = [.clock(label: elapsed.spokenLabel, start: snapshot.clockStart, written: elapsed.value)]
    }
}

/// The bottom line, drawn. VoiceOver hears ``TrailWidgetFooter/spoken``.
struct TrailWidgetFooterLine: View {
    let footer: TrailWidgetFooter
    /// Light-on-map, matching the chips above.
    let onMap: Bool

    private enum Metrics {
        static let spacing: Double = 6
        static let glyphSpacing: Double = 3
        static let trailingOpacity: Double = 0.85
        static let flag = "flag.pattern.checkered"
        /// How far the lead may shrink where it stands alone and is still
        /// too long for the line.
        static let leastScale: Double = 0.7
    }

    /// How the arrival is written, longest first: the line takes the first
    /// that fits beside its lead.
    private enum ArrivalForm {
        case time
        case words
    }

    var body: some View {
        Group {
            switch footer.lead {
            case let .clock(start):
                clockLine(from: start)
            case let .text(text):
                // A long translation, a narrow widget or larger text gives up the words
                // first, then the arrival. The last form is drawn whether it fits or not,
                // so it is the one that takes all the width and shrinks.
                ViewThatFits(in: .horizontal) {
                    line(text, arrival: .words)
                    line(text, arrival: .time)
                    lead(text)
                        .minimumScaleFactor(Metrics.leastScale)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .lineLimit(1)
        .accessibilityHidden(true)
    }

    private var leadStyle: AnyShapeStyle {
        onMap ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary)
    }

    private var trailingStyle: AnyShapeStyle {
        onMap ? AnyShapeStyle(Color.white.opacity(Metrics.trailingOpacity)) : AnyShapeStyle(.secondary)
    }

    /// A timer text takes all the width it is offered, so it is given the
    /// line and the chip keeps its own.
    private func clockLine(from start: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.spacing) {
            Text(countingUpFrom: start)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                .foregroundStyle(leadStyle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let metric = footer.metric {
                chip(metric.symbolName, metric.value)
            }
        }
    }

    /// The pause glyph, where the walk is paused, and what is left.
    private func lead(_ text: String) -> some View {
        HStack(spacing: Metrics.glyphSpacing) {
            if footer.isPaused {
                Image(systemName: "pause.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(leadStyle)
    }

    private func line(_ text: String, arrival form: ArrivalForm) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.spacing) {
            lead(text)
                .fixedSize()

            Spacer(minLength: 0)

            if let arrival = footer.arrival {
                switch form {
                case .words:
                    Text(arrival.words)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(trailingStyle)
                        .fixedSize()
                case .time:
                    chip(Metrics.flag, arrival.time)
                }
            }
        }
    }

    private func chip(_ symbolName: String, _ value: String) -> some View {
        TrailWidgetChip(symbolName: symbolName, value: value, spacing: Metrics.glyphSpacing)
            .font(.caption2.weight(.medium))
            .foregroundStyle(trailingStyle)
            .fixedSize()
    }
}
