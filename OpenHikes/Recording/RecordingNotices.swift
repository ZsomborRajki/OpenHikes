//
//  RecordingNotices.swift
//  OpenHikes
//
//  The recording card's two notices: a recording recovered after a relaunch,
//  and what degrades a track without stopping it.

import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if os(iOS)
import UIKit
#endif

struct RecordingRecoveryNotice: View {
    let recorder: HikeRecorder

    private let noticePadding: CGFloat = 12
    private let noticeRadius: CGFloat = 12
    private let noticeSpacingResumed: CGFloat = 10
    private let noticeSpacingDecision: CGFloat = 6

    @ViewBuilder var body: some View {
        switch recorder.recoveryState {
        case .absent: EmptyView()
        case .resumed:
            HStack(spacing: noticeSpacingResumed) {
                Label(
                    "Recording resumed after OpenHikes restarted.",
                    systemImage: "arrow.clockwise.circle"
                )
                .font(.subheadline)
                Spacer()
                RoleButton(.close, isIconOnly: true) {
                    recorder.dismissRecoveryNotice()
                }
                .font(.caption.weight(.semibold))
                .minimumTapTarget()
                .accessibilityIdentifier("recording-recovery-dismiss")
            }
            .padding(noticePadding)
            .glassSurface(
                .regular.tint(.orange),
                in: .rect(cornerRadius: noticeRadius)
            )
        case .needsDecision(let summary):
            VStack(alignment: .leading, spacing: noticeSpacingDecision) {
                Label("Recovered recording", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                let points = summary.pointCount.formatted()
                let seconds = max(0, summary.lastUpdatedAt.timeIntervalSince(summary.startedAt))
                let length = HikeFormat.length(summary.distanceMeters)
                Text("\(length) · \(points) points · \(HikeFormat.duration(seconds))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(
                        """
                        \(HikeFormat.spokenLength(summary.distanceMeters)) · \(points) points · \
                        \(HikeFormat.spokenDuration(seconds))
                        """
                    )
                Text("Resume it, or stop it if your hike is over.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(noticePadding)
            .glassSurface(
                .regular.tint(.orange),
                in: .rect(cornerRadius: noticeRadius)
            )
        }
    }
}

/// Warns about what quietly degrades a recording without stopping it, and
/// never blocks it.
struct RecordingConditionsNotice: View {
    let recorder: HikeRecorder

    var body: some View {
        #if os(iOS)
        if recorder.isActive, !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        #endif
    }

    #if os(iOS)
    private var warnings: [String] {
        var warnings: [String] = []
        if let notice = recorder.storageNotice {
            warnings.append(notice)
        }
        // The energy profile's own words, because a second message about the
        // same condition would contradict it.
        if let reason = recorder.energyNotice {
            warnings.append(reason)
        }
        if UIApplication.shared.backgroundRefreshStatus != .available {
            warnings.append(
                String(
                    localized: "Background App Refresh is off, so the track may be sparse while OpenHikes isn’t open."
                )
            )
        }
        return warnings
    }
    #endif
}
