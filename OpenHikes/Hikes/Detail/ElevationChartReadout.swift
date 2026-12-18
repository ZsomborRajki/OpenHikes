//
//  ElevationChartReadout.swift
//  OpenHikes
//
//  The line over the elevation graph: the height under the tracker and how
//  far along the trail it is, and beside them the lowest and the highest the
//  trail reaches.
//
//  The first two were a callout over the tracker's point — see
//  ``ElevationChartView``'s header for why it went. The last two were rows of
//  the hike's statistics, six sections below the graph they describe.
//
//  Two views, because only one of them moves. ``ElevationReadoutPosition``
//  reads the tracker, as the graph's marks do, so a scrub step or a fix
//  redraws it and nothing beside it. The extremes are the profile's, and are
//  drawn when the profile changes.
//

import OpenHikesData
import SwiftUI

struct ElevationChartReadout: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let profile: RouteProfile
    /// Tracker/live-follow positions — see ``TrackerState``. Passed on, and
    /// never read here.
    let tracker: TrackerState
    /// See ``ElevationChartView/showsExtremes``.
    let showsExtremes: Bool

    var body: some View {
        // Side by side, and at an accessibility text size the extremes go
        // under the position rather than squeeze it, for the reason
        // ``StatStrip`` becomes a column. Decided by the size and not by
        // what fits: a `ViewThatFits` builds every arrangement it weighs, so
        // the position would be two views reading the tracker, both drawn
        // again on every scrub step.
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
        HikeFormat.elevation(Measurement(value: meters, unit: UnitLength.meters))
    }
}

/// The room an ``ElevationChartView`` takes, with nothing in it: what a
/// screen holds open while the line its graph is drawn from is read, so
/// that nothing under the graph moves when it lands.
///
/// A line of the readout's own type over the plot's height, so it grows
/// with the text size as the readout does. One line: at an accessibility
/// size the readout is two, and the room is the smaller by the second.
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

/// The height under the tracker, and how far along the trail that is, in
/// the sentence the graph speaks them in: the height in the weight of a
/// figure, and "at 6.7 km" beside it. Without the word the two read as a
/// pair of heights, and at the trailhead as "586 m 0 m".
///
/// Silent to VoiceOver: the graph is one element, and its value says both —
/// see ``ElevationChartView``.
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

/// The lowest and the highest the trail reaches, each behind a glyph in
/// place of a word, and spoken by the words the hike's statistics listed
/// them under.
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

    /// One figure, and the element that speaks it.
    ///
    /// The element is not the text. A line of caption is fourteen points
    /// tall, which is too small a region to land on, for a finger exploring
    /// by touch and for the audit that measures it. So the text is silent,
    /// and an element the size of a tap target lies over it: an overlay may
    /// be larger than what it lies over, and takes no room in the layout.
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
