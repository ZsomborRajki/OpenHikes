//
//  TrailWidgetFooter.swift
//  OpenWidget
//
//  The Trail widget's bottom line: drawn only while something is happening.
//
//  A trail nobody is on has no bottom line. The widget is a map, and with
//  nothing under way the map keeps its lower edge. Somebody on the trail gets
//  what is left of it, and when they arrive. A recording gets its clock.
//
//  | Subject              | Leading                 | Trailing                    |
//  |----------------------|-------------------------|-----------------------------|
//  | A walk along a trail | time left, or distance  | when it arrives             |
//  | A follow, no walk    | distance left           | nothing                     |
//  | A recording          | the clock               | the chip the header cut off |
//
//  **The clock is the one thing here that moves.** WidgetKit redraws a
//  recording every twenty minutes at best, and `Text(timerInterval:)` is
//  ticked by the system between two of them at no cost to the budget. It is
//  the session's clock, which a pause does not stop, for the reason the
//  Trail Stats widget's heading gives (`TrailStatsPresentation`): the glyph
//  that leads the top line says the recording is paused. VoiceOver is given
//  the same clock, counting (`WidgetSpokenValue`).
//
//  **The arrival is a clock time, and goes when it has passed**, as on the
//  Trail Stats widget: it stays true between two writes, which a time left
//  does not, and the timeline holds an entry dated at the arrival so that it
//  is gone on time (`TrailWidgetProvider.timeline(from:)`). The time left
//  of a walk under way goes with it, and the line says the distance left
//  instead (`SharedTrailSnapshot.secondsLeft(asOf:)`).
//
//  **The trailing chip is the header's overflow.** The small size's header
//  has room for two of a recording's three chips. The third, the average
//  speed, has this line to stand on, so the small size shows every figure the
//  larger ones do.
//
//  A value and not a view, as `TrailStatsPresentation` is: a suite reads the
//  words without rendering a widget.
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

        if walk?.state == .finished {
            lead = .text(WalkWords.finished)
            arrival = nil
            spoken = [.words(WalkWords.finished)]
            return
        }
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
        // (`SharedTrailSnapshot.progressStatusText`). The time is not.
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

/// The bottom line, drawn. Decoration to VoiceOver, like everything else on
/// the widget: its one element speaks ``TrailWidgetFooter/spoken``, the
/// clock included.
struct TrailWidgetFooterLine: View {
    let footer: TrailWidgetFooter
    /// Light-on-map, matching the chips above.
    let onMap: Bool

    private enum Metrics {
        static let spacing: Double = 6
        static let glyphSpacing: Double = 3
        static let trailingOpacity: Double = 0.85
        /// Far enough ahead that no recording reaches it, as on the Trail
        /// Stats widget's heading.
        static let openEnded: TimeInterval = 60 * 60 * 24 * 7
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
                // A long translation, a narrow widget or text set larger
                // gives up the words first, then the arrival. The last form
                // is drawn whether it fits or not, so it is the one that
                // takes the width there is: a lead longer than the line is
                // set smaller, and cut short before it leaves the widget.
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
            Text(timerInterval: start...start.addingTimeInterval(Metrics.openEnded), countsDown: false)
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

    /// A glyph and a figure, as the header's chips are drawn.
    private func chip(_ symbolName: String, _ value: String) -> some View {
        HStack(spacing: Metrics.glyphSpacing) {
            Image(systemName: symbolName)
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(value)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(trailingStyle)
        .fixedSize()
    }
}
