//
//  TrailDetailView.swift
//  OpenHikesWatch
//
//  The four figures a hiker looks at their wrist for, and the button that
//  records the trail they are on. A sheet over ``TrailMapScreen``.
//
//  ``FollowFigures`` is the only view here that reads ``WatchFollowState``, so
//  a fix redraws it and nothing else.
//

import Foundation
import OpenHikesShared
import SwiftUI

struct TrailDetailView: View {
    let trail: WatchTrailPackage

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                FollowFigures(trail: trail)
                RecordAlongTrailButton()
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(trail.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FollowFigures: View {
    let trail: WatchTrailPackage

    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            if let position = model.follow.position {
                ProgressView(value: position.fractionComplete)
                    .tint(Color(hex: trail.tintHex) ?? .green)
                    .accessibilityLabel("Progress along the trail")
                    .accessibilityValue("\(WidgetFormat.wholePercent(position.fractionComplete)) percent")
                Grid(horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        WatchFigure(
                            title: "Left",
                            value: WidgetFormat.length(meters: position.remainingMeters),
                            spokenValue: WidgetFormat.length(meters: position.remainingMeters, width: .wide)
                        )
                        // A key of its own, apart from the "Done" on a close
                        // button: Spanish has «Completado» here and «OK» there.
                        WatchFigure(
                            caption: String(localized: "follow.done", defaultValue: "Done"),
                            value: WidgetFormat.percent(position.fractionComplete)
                        )
                    }
                    GridRow {
                        WatchFigure(
                            title: "Trail",
                            value: elevationText(position),
                            spokenValue: elevationText(position, width: .wide)
                        )
                        WatchFigure(
                            title: "Off",
                            value: offTrailText(position),
                            spokenValue: offTrailText(position, width: .wide)
                        )
                    }
                }
            } else {
                Text("Finding you on the trail…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("\(WidgetFormat.length(meters: trail.totalDistanceMeters)) in all")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(WidgetFormat.length(meters: trail.totalDistanceMeters, width: .wide)) in all")
            climb
        }
    }

    /// The trail's own climb and descent, which the phone measures over the
    /// whole route: see `WatchTrailPackaging`. Beneath the grid, because they
    /// do not move with the hiker.
    ///
    /// Both or neither: a route whose points carry no heights has none, and "0
    /// m" would read as flat.
    @ViewBuilder private var climb: some View {
        if let gain = trail.elevationGainMeters, let loss = trail.elevationLossMeters {
            let up = WidgetFormat.elevation(meters: gain)
            let down = WidgetFormat.elevation(meters: loss)
            Text("\(Image(systemName: "arrow.up.right")) \(up)   \(Image(systemName: "arrow.down.right")) \(down)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                // Two arrows and two numbers read aloud do not tell themselves
                // apart.
                .accessibilityLabel(
                    """
                    \(WidgetFormat.elevation(meters: gain, width: .wide)) of climb, \
                    \(WidgetFormat.elevation(meters: loss, width: .wide)) of descent
                    """
                )
        }
    }

    private typealias Width = Measurement<UnitLength>.FormatStyle.UnitWidth

    /// `width` is `.wide` for VoiceOver, here and below.
    private func elevationText(_ position: WatchRouteTracker.Position, width: Width = .abbreviated) -> String {
        guard let elevation = position.trailElevationMeters else { return "—" }
        return WidgetFormat.elevation(meters: elevation, width: width)
    }

    /// Said off the trail too: see
    /// ``WatchRouteTracker/Position/offRouteMeters``.
    private func offTrailText(_ position: WatchRouteTracker.Position, width: Width = .abbreviated) -> String {
        position.isOnTrail
            ? String(localized: "On", comment: "The Off figure for a hiker who is on the trail")
            : WidgetFormat.length(meters: position.offRouteMeters, width: width)
    }
}

/// Starts a recording named after the trail, from the trail's own screen.
private struct RecordAlongTrailButton: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    /// Whether the recorder's reason for not recording is from this visit. The
    /// recorder keeps one until it is closed on the Record screen, so it can be
    /// about an earlier hike, or a permission granted in Settings since.
    @State private var isReasonCurrent = false

    var body: some View {
        content
            .onChange(of: model.recorder.phase) { isReasonCurrent = true }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { isReasonCurrent = false }
            }
    }

    @ViewBuilder private var content: some View {
        switch model.recorder.phase {
        case .idle, .failed, .saved:
            if model.isPhoneRecording {
                // Said, not offered: ``WatchModel/startRecording(alongTrail:)``
                // refuses while the phone records, and a button would do
                // nothing.
                Label("Your iPhone is recording", systemImage: "iphone.radiowaves.left.and.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                if isReasonCurrent, case .failed(let message) = model.recorder.phase {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                Button {
                    Task { await startRecording() }
                } label: {
                    Label("Record This Hike", systemImage: "record.circle")
                }
                .tint(.red)
            }
        case .unsaved:
            // Said, not offered: ``WatchRecorder/start(trailHikeID:title:)``
            // refuses to begin over a walk not written yet. The Record screen
            // retries it.
            Label("Last hike not saved", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
        case .preparing, .saving, .checkingJournal:
            ProgressView()
        case .interrupted, .unreadableJournal:
            // Not a second Start, which would begin over the interrupted walk.
            Label("A hike was interrupted — see Record", systemImage: "exclamationmark.arrow.circlepath")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .recording, .paused:
            Label("Recording", systemImage: "record.circle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    /// Starts, and tells VoiceOver why it could not: the reason comes up above
    /// the button, where nothing would read it out.
    private func startRecording() async {
        await model.startRecording(alongTrail: true)
        guard !model.isPhoneRecording, case .failed(let message) = model.recorder.phase else { return }
        // A second refusal can leave the phase as it was, and no change to see.
        isReasonCurrent = true
        // High, because the button comes back, or a permission prompt closes,
        // at the same moment, and what VoiceOver reads then would cut an
        // ordinary announcement off.
        var words = AttributedString(message)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }
}
