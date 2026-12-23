//
//  ElevationChartReadout.swift
//  OpenHikes
//
//  The line over the elevation graph: the height under the tracker and how far
//  along the trail it is, and beside them the lowest and the highest the trail
//  reaches.
//
//  Two views, because only one of them moves. ``ElevationReadoutPosition``
//  reads the tracker, so a scrub step or a fix redraws it and not the extremes.
//

import OpenHikesData
import SwiftUI

struct ElevationChartReadout: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let profile: RouteProfile
    /// Passed on, and never read here: see ``TrackerState``.
    let tracker: TrackerState
    /// See ``ElevationChartView/showsExtremes``.
    let showsExtremes: Bool

    var body: some View {
        // The extremes go under the position at an accessibility text size.
        // Decided by the size and not by a `ViewThatFits`, which builds every
        // arrangement it weighs: two views would read the tracker on every
        // scrub step.
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    position
                    extremes
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    position
                    Spacer(minLength: 0)
                    extremes
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var position: some View {
        ElevationReadoutPosition(profile: profile, tracker: tracker)
    }

    @ViewBuilder private var extremes: some View {
        if showsExtremes, let range = profile.elevationRange {
            ElevationReadoutExtremes(
                lowest: Self.elevation(range.lowerBound),
                highest: Self.elevation(range.upperBound)
            )
        }
    }

    static func elevation(_ meters: Double) -> String {
        HikeFormat.elevation(meters)
    }
}

/// The room an ``ElevationChartView`` takes, with nothing in it, held open
/// while the line is read so that nothing under the graph moves when it lands.
/// A line of the readout's own type, so it grows with the text size. At an
/// accessibility size the readout has two lines, and this is short by the
/// second.
struct ElevationChartRoom: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ElevationChartView.readoutSpacing) {
            Text(verbatim: " ")
                .font(.headline.monospacedDigit())
                .lineLimit(1)
            Color.clear
                .frame(height: ElevationChartView.chartHeight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hidden()
        .accessibilityHidden(true)
    }
}

/// The height under the tracker, "at" how far along the trail it is. Without
/// the word the two read as a pair of heights.
///
/// Silent to VoiceOver: the graph is one element, whose value says both.
private struct ElevationReadoutPosition: View {
    let profile: RouteProfile
    let tracker: TrackerState

    var body: some View {
        if let sample = profile.sample(atDistance: tracker.trackerDistance) {
            let elevation = Text(ElevationChartReadout.elevation(sample.elevation))
                .font(.headline.monospacedDigit())
                .foregroundStyle(.primary)
            let distance = Text(
                Measurement(value: sample.distanceMeters, unit: UnitLength.meters)
                    .formatted(.measurement(width: .abbreviated, usage: .road))
            )
            Text("\(elevation) at \(distance)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityHidden(true)
        }
    }
}

/// The lowest and the highest the trail reaches, each behind a glyph, and
/// spoken by name.
private struct ElevationReadoutExtremes: View {
    let lowest: String
    let highest: String

    var body: some View {
        HStack(spacing: 12) {
            figure(lowest, systemImage: "arrow.down.to.line", label: "Min Elevation")
            figure(highest, systemImage: "arrow.up.to.line", label: "Max Elevation")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    /// One figure, and the element that speaks it. A line of caption is
    /// fourteen points tall, too small a region to land on, so the text is
    /// silent and an element the size of a tap target lies over it. An overlay
    /// takes no room in the layout.
    private func figure(_ value: String, systemImage: String, label: LocalizedStringKey) -> some View {
        HStack(spacing: 3) {
            Image(systemName: systemImage)
            Text(value)
        }
        .accessibilityHidden(true)
        .overlay {
            Color.clear
                .minimumTapTarget()
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityValue(value)
        }
    }
}
