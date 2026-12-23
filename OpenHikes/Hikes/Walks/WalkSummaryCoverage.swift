//
//  WalkSummaryCoverage.swift
//  OpenHikes
//
//  What a walk's summary leads with: how much of the trail the walk covered,
//  over the trail's profile with the covered stretches in the hike's color. A
//  trail with no heights, and a walk whose hike has gone, get a bar.
//

import OpenHikesData
import OpenHikesShared
import SwiftUI

struct WalkSummaryCoverage: View {
    let walk: HikeWalk
    let graph: ElevationGraph
    /// Whether the trail is known to have changed since the walk.
    let trailHasChanged: Bool
    /// Passed on and never read here: see ``TrackerState``.
    let tracker: TrackerState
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

    /// Silent: the line over it speaks the same share.
    private var bar: some View {
        ProgressView(value: walk.coveredFraction)
            .progressViewStyle(.linear)
            .tint(hike?.tintOpaque ?? .green)
            .accessibilityHidden(true)
    }
}

/// The share of the trail a walk covered, how it ended, and what it left, as
/// one element.
private struct WalkCompletionLine: View {
    let walk: HikeWalk

    /// The whole number the figure draws.
    private var percent: Int { WidgetFormat.wholePercent(walk.coveredFraction) }

    var body: some View {
        let left = WalkSummaryView.leftUnhiked(walk.uncoveredMeters)
        // Beside the figure where the two fit one line, and under it where they
        // do not. There both wrap, or the largest text sizes cut the words off.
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
                // Its own height, or a caption squeezed to one line is cut.
                .fixedSize(horizontal: false, vertical: wraps)
        }
    }

    private func spoken(_ left: Double?) -> Text {
        if let left {
            Text("\(percent) percent complete, \(WalkSummaryView.length(left)) remaining")
        } else {
            Text("\(percent) percent complete")
        }
    }
}

/// The trail's profile with the walk's stretches on it. A view of its own, so
/// a new hike color redraws the graph and nothing above it.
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
                // With *Follow* on the pin is the live location's, and is
                // handed back as the finger lifts.
                if !scrubbing, hike?.autoFollowEnabled == true {
                    pin.move(highlight, to: nil)
                }
            }
        )
        .equatable()
    }
}
