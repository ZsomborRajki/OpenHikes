//
//  RecordingStatsSection.swift
//  OpenHikes
//
//  The live numbers: the strip a saved hike's detail heads its own with, and
//  the rest in a list, where the detail draws a grid.
//

import OpenHikesData
import SwiftUI

/// Distance, duration and ascent in the strip, and the rest in the list.
///
/// This is the per-fix reader, and so the boundary for it:
/// `HikeRecorder.stats` is a `let`, which `@Observable` does not instrument,
/// so ``RecordingCard`` can hand it down without re-running on every fix.
struct RecordingStatsSection: View {
    let recorder: HikeRecorder

    private var stats: RecordingStats { recorder.stats }

    var body: some View {
        VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
            StatStrip {
                StatFigure(label: "Distance", value: distance)
                RecordingDurationFigure(recorder: recorder)
                StatFigure(label: "Elevation Gain", value: elevationGain)
            }
            StatList {
                StatRow(label: "Moving", value: HikeFormat.duration(stats.movingSeconds))
                StatRow(label: "Current Speed", value: currentSpeed)
                StatRow(label: "Avg Speed", value: averageSpeed, spokenLabel: "Average Speed")
                StatRow(label: "Accuracy", value: accuracy)
                // `StatRow` is already one label/value element. UI automation
                // waits on this identifier.
                StatRow(label: "Points", value: stats.pointCount.formatted())
                    .accessibilityIdentifier("recording-point-count")
            }
        }
    }

    private var distance: String {
        Measurement(value: stats.distanceMeters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    private var elevationGain: String {
        guard let meters = stats.elevationGainMeters else { return "—" }
        return HikeFormat.elevation(meters)
    }

    private var averageSpeed: String {
        guard let metersPerSecond = stats.averageSpeedMetersPerSecond else { return "—" }
        return HikeFormat.speed(metersPerSecond)
    }

    /// The last few minutes, not the whole walk, and the word "Stopped" and
    /// not a small number, because the distance beside this has stopped
    /// counting too.
    private var currentSpeed: String {
        if stats.isStationary { return String(localized: "Stopped") }
        guard let metersPerSecond = stats.recentSpeedMetersPerSecond else { return "—" }
        return HikeFormat.speed(metersPerSecond)
    }

    /// A radius, formatted like the distance above it.
    private var accuracy: String {
        guard let horizontalAccuracy = stats.horizontalAccuracy else { return String(localized: "Searching…") }
        guard horizontalAccuracy <= RecordingFixPolicy.maximumHorizontalAccuracy else {
            return String(localized: "Weak signal")
        }
        let radius = Measurement(value: horizontalAccuracy, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        return "±\(radius)"
    }
}

/// The segments the walk's pauses have cut it into so far, or nothing until a
/// pause has: see ``HikeSegmentList``.
///
/// Its own view because the segment in progress moves per fix, and read from
/// ``RecordingCard``'s body it would put the whole card on that clock.
struct RecordingSegmentSection: View {
    let stats: RecordingStats

    var body: some View {
        HikeSegmentList(segments: stats.segments)
    }
}

/// The strip's duration, the one figure that changes with no fix behind it.
///
/// Its own view so that the 1 Hz tick redraws this figure and not the strip,
/// and the strip's per-fix redraw skips it.
private struct RecordingDurationFigure: View {
    private static let label: LocalizedStringKey = "Duration"

    let recorder: HikeRecorder
    /// Whether a `TimelineView` is in the hierarchy at all, which only SwiftUI
    /// can answer. It changes a handful of times a hike.
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // Only while the readout is on screen: iOS does not suspend a
        // `TimelineView` in an app held awake by background location, and it
        // was measured redrawing at 1 Hz with the screen off. The value comes
        // from a timestamp, so nothing is lost by not counting.
        if recorder.sessionStartedAt == nil {
            StatFigure(label: Self.label, value: "—")
        } else if scenePhase == .active {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                // The tick only says when to redraw.
                // ``HikeRecorder/elapsedSeconds()`` counts from a monotonic
                // source where it has one.
                StatFigure(label: Self.label, value: HikeFormat.duration(recorder.elapsedSeconds()))
            }
        } else {
            StatFigure(label: Self.label, value: HikeFormat.duration(recorder.elapsedSeconds()))
        }
    }
}
