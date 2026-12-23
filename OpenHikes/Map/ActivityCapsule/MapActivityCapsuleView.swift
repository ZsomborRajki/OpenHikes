//
//  MapActivityCapsuleView.swift
//  OpenHikes
//
//  What the activity capsule's status draws: the phase with its dot, and under
//  it the clock and, for a recording, the distance.
//
//  SwiftUI for the clock, which ticks by itself through
//  `Text(timerInterval:)`, so no body runs for it. A root of its own, so what
//  it reads per fix re-runs nothing on the map or in the sheet. The UIKit
//  button around it speaks for it: see ``MapActivityCapsuleControlsView``.
//

import OpenHikesData
import SwiftUI

struct MapActivityCapsuleStatus: View {
    let capsule: MapActivityCapsule
    /// Handed in by the UIKit view around it: kept while the capsule fades out, and
    /// none once it is hidden.
    let activity: MapActivityCapsule.Activity?

    var body: some View {
        Group {
            switch activity {
            case .recording:
                RecordingCapsuleStatus(recorder: capsule.recorder)
            case let .walk(hikeID):
                WalkCapsuleStatus(walk: capsule.walk, hikeID: hikeID)
            case nil:
                EmptyView()
            }
        }
        .accessibilityHidden(true)
    }
}

private struct RecordingCapsuleStatus: View {
    let recorder: HikeRecorder

    var body: some View {
        CapsuleStatusText(dot: recorder.phase.dotColor, title: recorder.phase.accessibilityTitle) {
            RecordingClockAndDistance(recorder: recorder)
        }
    }
}

private struct WalkCapsuleStatus: View {
    let walk: TrailWalkSession
    let hikeID: UUID

    var body: some View {
        if let phase = walk.phase, walk.walkedHikeID == hikeID {
            CapsuleStatusText(
                dot: phase == .following ? .accentColor : .secondary,
                title: phase.title
            ) {
                ActivityClock(elapsed: walk.activeSeconds(), isRunning: phase == .following)
            }
        }
    }
}

private struct CapsuleStatusText<Figures: View>: View {
    let dot: Color
    let title: String
    @ViewBuilder let figures: () -> Figures

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dot)
                    .frame(width: CapsuleStatusMetrics.dotSize, height: CapsuleStatusMetrics.dotSize)
                Text(title)
                    .font(.footnote.weight(.semibold))
            }
            figures()
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(CapsuleStatusMetrics.minimumScale)
    }
}

/// Apart from its view, because a generic type stores no statics.
private enum CapsuleStatusMetrics {
    static let dotSize: CGFloat = 8
    /// How far the status may shrink before it gives up a character.
    static let minimumScale: CGFloat = 0.8
}
