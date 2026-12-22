//
//  WalkSummaryCoverage.swift
//  OpenHikes
//
//  What a walk's summary leads with: how much of the trail the walk covered,
//  and which of it.
//
//  The percentage and how the walk ended stand over the trail's profile,
//  which is drawn as the hike's own screen draws it, with the stretches the
//  walk covered in the hike's colour and the rest in none — see
//  ``ElevationChartCoverage``. It was a bar under the percentage, which said
//  how much and not which: a walk that turned round before the climb and one
//  that left out the flat road back to the car filled the same bar.
//
//  The bar is still what a trail with no heights gets, and a walk whose hike
//  has gone — see ``ElevationGraph``.
//
//  A touch on the graph moves the pin on the map, as it does on the hike's
//  screen, and the tracker starts where the walk got to rather than at the
//  trailhead: the furthest point, which the readout over the graph then
//  gives the height of.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkSummaryCoverage: View {
    let walk: HikeWalk
    let graph: ElevationGraph
    /// Whether the trail is known to have changed since the walk, which is
    /// said under a graph that can no longer show its stretches.
    let trailHasChanged: Bool
    /// The graph's tracker, passed on and never read here — see
    /// ``TrackerState``.
    let tracker: TrackerState
    /// The map's pin, which a touch on the graph moves as the summary's —
    /// see ``WalkSummaryPin``.
    let pin: WalkSummaryPin
    let highlight: RouteHighlight

    private var hike: Hike? { walk.hike }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WalkCompletionLine(walk: walk)
            switch graph {
            case let .profile(profile, coverage):
                WalkElevationChart(
                    hike: hike,
                    profile: profile,
                    coverage: coverage,
                    tracker: tracker,
                    pin: pin,
                    highlight: highlight
                )
            case .pending:
                // The bar, in the room the graph is about to take.
                ElevationChartRoom()
                    .overlay(alignment: .top) { bar }
            case .absent:
                bar
            }
            if trailHasChanged {
                Text("""
                This trail has changed since the hike, so the stretches \
                it covered can no longer be drawn along it.
                """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("walk-trail-changed")
            }
        }
    }

    /// The share of the trail covered, as a bar. Silent: the line over it
    /// speaks the same share.
    private var bar: some View {
        ProgressView(value: walk.coveredFraction)
            .progressViewStyle(.linear)
            .tint(hike?.tintOpaque ?? .green)
            .accessibilityHidden(true)
    }
}

/// The share of the trail a walk covered, how it ended, and what it left.
///
/// One element, spoken as a value rather than read off the figures:
/// "62 percent complete, 3.5 km remaining".
private struct WalkCompletionLine: View {
    let walk: HikeWalk

    /// What VoiceOver is told, the whole number the figure draws — see
    /// ``WidgetFormat/percent(_:locale:)``.
    private var percent: Int { WidgetFormat.wholePercent(walk.coveredFraction) }

    var body: some View {
        let left = WalkSummaryView.leftUnhiked(walk.uncoveredMeters)
        // What was left stands beside the figure where the two fit one line,
        // and under it where they do not: a larger text size, or a language
        // whose words for it are longer. Under it, both take the lines they
        // need: held to one, the largest text sizes cut "not hiked" off the
        // distance it explains.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                figure(wraps: false)
                Spacer(minLength: 0)
                remainder(left, wraps: false)
            }
            VStack(alignment: .leading, spacing: 2) {
                figure(wraps: true)
                remainder(left, wraps: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Completion")
        .accessibilityValue(spoken(left))
        .accessibilityIdentifier("walk-completion")
    }

    private func figure(wraps: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(WidgetFormat.percent(walk.coveredFraction))
                .font(.system(.title2, design: .rounded, weight: .bold))
                .monospacedDigit()
            Text(WalkRow.outcome(walk.endReason))
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(wraps ? nil : 1)
    }

    @ViewBuilder
    private func remainder(_ left: Double?, wraps: Bool) -> some View {
        if let left {
            Text("\(WalkSummaryView.length(left)) of the trail not hiked")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(wraps ? nil : 1)
                // Its own height, whatever the stack is offered: a caption
                // squeezed to one line is the cut this is here to end.
                .fixedSize(horizontal: false, vertical: wraps)
        }
    }

    /// The completion as VoiceOver reads it, with the remainder only when
    /// there is one — the rule ``WalkSummaryView/leftUnhiked(_:)`` sets.
    private func spoken(_ left: Double?) -> Text {
        if let left {
            Text("\(percent) percent complete, \(WalkSummaryView.length(left)) remaining")
        } else {
            Text("\(percent) percent complete")
        }
    }
}

/// The trail's profile with the walk's stretches on it.
///
/// A view of its own for the reason ``HikeElevationChart`` is one: the
/// hike's colour is read here, so a new one redraws the graph and nothing
/// above it.
private struct WalkElevationChart: View {
    let hike: Hike?
    let profile: RouteProfile
    let coverage: ElevationChartCoverage?
    let tracker: TrackerState
    let pin: WalkSummaryPin
    let highlight: RouteHighlight

    var body: some View {
        ElevationChartView(
            profile: profile,
            tint: hike?.tintOpaque ?? .green,
            coverage: coverage,
            tracker: tracker,
            onScrub: { distance in
                tracker.trackerDistance = distance
                pin.move(highlight, to: profile.coordinate(atDistance: distance))
            },
            onScrubbingChanged: { scrubbing in
                // With *Follow* on the pin is the live location's on the
                // hike's own screen: handed back as the finger lifts, as
                // that screen hands its own back.
                if !scrubbing, hike?.autoFollowEnabled == true {
                    pin.move(highlight, to: nil)
                }
            }
        )
        .equatable()
    }
}
