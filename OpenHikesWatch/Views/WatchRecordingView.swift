//
//  WatchRecordingView.swift
//  OpenHikesWatch
//
//  Starting, pausing and stopping a walk, and the figures while it runs.
//
//  Whether the phone's recording, the watch's own or both are here is
//  ``WatchRecordPanels``' answer.
//
//  Double Tap pauses and resumes either recording. It never stops, because a
//  hand closing on a pole can fire it, and never starts, because a mistaken
//  start is a hike to delete.
//
//  This body reads `model.recorder.phase` and `isAutoPaused`, which change when
//  the hiker does something. Everything that changes per fix or per sample is
//  read in ``RecordingFigures``, ``HeartRateFigure`` and
//  ``PhoneRecordingPanel``.
//

import Foundation
import OpenHikesShared
import SwiftUI

struct WatchRecordingView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        let panels = WatchRecordPanels(isPhoneRecording: model.isPhoneRecording, watch: model.recorder.phase)
        ScrollView {
            VStack(spacing: 10) {
                if panels.showsPhone, let phone = model.phoneRecording {
                    PhoneRecordingPanel(recording: phone)
                    // The phone's answer stays with the phone's buttons.
                    commandRefusal
                    if panels.showsWatch { Divider() }
                }
                // One place for it, whatever the phone does: a move would close
                // an open Discard question.
                if panels.showsWatch { watchRecording(offersRecording: panels.offersRecording) }
                if !panels.showsPhone { commandRefusal }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Record")
        .navigationBarTitleDisplayMode(.inline)
        // The phone refused a command. The buttons that send one are disabled
        // until it answers, so nothing else on them says so.
        .sensoryFeedback(trigger: model.commandRefusal) { _, refusal in
            refusal == nil ? nil : HapticMoment.walkFailed.feedback
        }
    }

    @ViewBuilder private var commandRefusal: some View {
        if let refusal = model.commandRefusal {
            RefusalNote(text: refusal) { model.acknowledgeRefusal() }
        }
    }

    private func watchRecording(offersRecording: Bool) -> some View {
        VStack(spacing: 10) {
            switch model.recorder.phase {
            case .idle:
                idle
            case .preparing:
                ProgressView("Starting…")
            case .saving:
                ProgressView("Saving…")
            case .checkingJournal:
                ProgressView()
            case .recording, .paused:
                RecordingFigures()
                controls
            case .saved(let walk):
                saved(walk)
            case .unsaved(let walk):
                UnsavedWalkPanel(walk: walk)
            case let .interrupted(recovered, interruption, continueRefusal):
                InterruptedWalkPanel(
                    recovered: recovered,
                    interruption: interruption,
                    continueRefusal: continueRefusal,
                    offersContinue: offersRecording
                )
            case .unreadableJournal:
                UnreadableJournalPanel(offersRecording: offersRecording)
            case .failed(let message):
                failed(message)
            }
        }
    }

    private var idle: some View {
        VStack(spacing: 8) {
            Button {
                Task { await model.startRecording(alongTrail: false) }
            } label: {
                Label("Start Hike", systemImage: "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .tint(.red)
            Text(
                """
                Records on this watch, with or without your iPhone. \
                The hike goes to your iPhone when it’s back in range.
                """
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 8) {
            if model.recorder.phase == .paused {
                Button {
                    model.resumeRecording()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .labelStyle(.iconOnly)
                }
                .tint(.green)
                .accessibilityLabel("Resume recording")
                .handGestureShortcut(.primaryAction)
            } else {
                Button {
                    model.recorder.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .labelStyle(.iconOnly)
                }
                .tint(.orange)
                .accessibilityLabel("Pause recording")
                .handGestureShortcut(.primaryAction)
            }
            Button {
                Task { await model.recorder.stop() }
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .labelStyle(.iconOnly)
            }
            .tint(.red)
            .accessibilityLabel("Stop recording")
        }
        if model.recorder.phase == .paused {
            // The phone's words. The line for a pause by hand would be wrong
            // here: the walk away from the stop is the next segment's, not left
            // out.
            Group {
                if model.recorder.isAutoPaused {
                    Text("Auto-paused — recording resumes when you walk on.")
                } else {
                    Text("Paused. The ground you cover now isn’t part of the hike.")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
    }

    private func saved(_ walk: WatchRecordedWalk) -> some View {
        VStack(spacing: 6) {
            Label("Hike Kept", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(WidgetFormat.length(meters: walk.distanceMeters))
                .font(.title3.monospacedDigit())
                .accessibilityLabel(WidgetFormat.length(meters: walk.distanceMeters, width: .wide))
            Text(
                model.queuedWalkCount > 0
                    ? String(localized: "Waiting for your iPhone. It’ll go across on its own.")
                    : String(localized: "Sent to your iPhone.")
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            RoleButton(.confirm, isIconOnly: true) { model.recorder.acknowledge() }
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 6) {
            Label("Not Recording", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .multilineTextAlignment(.center)
            RoleButton(.close, isIconOnly: true) { model.recorder.acknowledge() }
        }
    }
}

/// A stopped walk the watch could not write, and the two ways out of it. Try
/// Again and not OK: this is the only copy, and an OK would throw it away on a
/// tap that reads as an acknowledgement.
private struct UnsavedWalkPanel: View {
    let walk: WatchRecordedWalk

    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            Label("Hike Not Saved", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(WidgetFormat.length(meters: walk.distanceMeters))
                .font(.title3.monospacedDigit())
                .accessibilityLabel(WidgetFormat.length(meters: walk.distanceMeters, width: .wide))
            Text("This watch is out of storage. Free up some space, then try again.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") { Task { await model.recorder.retrySave() } }
            DiscardHikeButton()
        }
    }
}

/// The live figures: ``WatchRecordingFigures`` words and formats them, and this
/// lays them out.
private struct RecordingFigures: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        let stats = model.recorder.stats
        let walk = stats.walk
        let figures = WatchRecordingFigures(
            distanceMeters: walk.distanceMeters,
            elevationGainMeters: walk.elevationGainMeters,
            averageSpeedMetersPerSecond: walk.averageSpeedMetersPerSecond
        )
        return VStack(spacing: 4) {
            Text(WidgetFormat.duration(seconds: walk.activeSeconds))
                .font(.title2.monospacedDigit())
                .accessibilityLabel("Time hiking")
                .accessibilityValue(WidgetFormat.spokenDuration(seconds: walk.activeSeconds))
            // Top-aligned, so that a caption that wraps does not lower the
            // value beside it.
            Grid(alignment: .top, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    WatchFigure(figures.distance)
                    WatchFigure(figures.climb)
                }
                GridRow {
                    WatchFigure(figures.averageSpeed)
                    HeartRateFigure(stats: stats)
                }
            }
            if walk.fixCount == 0 {
                Text("Finding your position…")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The heart rate. A view of its own, so that a sample, or a reading going
/// stale, redraws this figure and not the panel.
private struct HeartRateFigure: View {
    let stats: WatchRecordingStats

    var body: some View {
        // Read here and handed to the timeline as values, so that no figure
        // depends on SwiftUI noticing a read inside its closure.
        let beats = stats.heartRateBPM
        let sampledAt = stats.heartRateSampledAt
        // Nothing announces a reading going stale: a sensor that has stopped
        // sends no sample.
        let redraws = WatchRecordingFigures.heartRateRedraws(sampledAt: sampledAt)
        return TimelineView(.explicit(redraws)) { context in
            WatchFigure(WatchRecordingFigures.heartRate(bpm: beats, sampledAt: sampledAt, now: context.date))
        }
    }
}

/// The phone's recording, shown and driven from the wrist, and the only view
/// that reads the pending command.
private struct PhoneRecordingPanel: View {
    let recording: WatchPhoneRecording

    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            Label("On Your iPhone", systemImage: "iphone")
                .font(.caption2)
                .foregroundStyle(.secondary)
            clock
            WatchFigure(
                title: "Distance",
                value: WidgetFormat.length(meters: recording.distanceMeters),
                spokenValue: WidgetFormat.length(meters: recording.distanceMeters, width: .wide)
            )
            if let trail = recording.trailName {
                // Hedged as the phone's own screen hedges it: the hiker may
                // have stepped off that path since.
                Text(recording.isTrailNameStale ? String(localized: "Last on \(trail)") : trail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            controls
        }
        // The phone's answer to a command, not the tap that sent it. Silent
        // when the recording ends: the watch is told that the phone stopped and
        // never whether it kept the walk.
        .sensoryFeedback(trigger: recording.state) { old, new in
            guard new != .idle else { return nil }
            return HapticMoment.walk(
                from: old.hapticWalkState,
                to: new.hapticWalkState
            )?.feedback
        }
    }

    /// ``WatchPhoneRecording/clockAnchor`` is `nil` while paused, so that a
    /// paused walk shows a still number.
    @ViewBuilder private var clock: some View {
        if let anchor = recording.clockAnchor {
            Text(anchor, style: .timer)
                .font(.title2.monospacedDigit())
                .accessibilityLabel("Time hiking")
                // The timer itself, which the system ticks: words would stand
                // still until the phone's next update.
                .accessibilityValue(Text(anchor, style: .timer))
        } else {
            Text(WidgetFormat.duration(seconds: recording.elapsedSeconds))
                .font(.title2.monospacedDigit())
                .accessibilityLabel("Time hiking")
                .accessibilityValue(WidgetFormat.spokenDuration(seconds: recording.elapsedSeconds))
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if recording.state == .paused {
                button(.resume, "Resume recording on your iPhone", "play.fill", .green)
                    .handGestureShortcut(.primaryAction)
            } else {
                button(.pause, "Pause recording on your iPhone", "pause.fill", .orange)
                    .handGestureShortcut(.primaryAction)
            }
            button(.stop, "Stop recording on your iPhone", "stop.fill", .red)
        }
    }

    private func button(
        _ action: WatchRecordingCommand.Action,
        _ label: LocalizedStringKey,
        _ symbol: String,
        _ tint: Color
    ) -> some View {
        Button {
            model.command(action)
        } label: {
            if model.pendingCommand == action {
                ProgressView()
            } else {
                Image(systemName: symbol)
            }
        }
        .tint(tint)
        // Every button waits for the one answer: Stop pressed while Pause is in
        // flight would ask about a state neither was issued against.
        .disabled(model.pendingCommand != nil)
        .accessibilityLabel(label)
    }
}

/// What the phone said when it would not do something, shown until it is
/// dismissed, since a glance at a wrist would miss a banner.
private struct RefusalNote: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Text(text)
                .font(.caption2)
                .multilineTextAlignment(.center)
            RoleButton(.close, isIconOnly: true, action: dismiss)
                .buttonStyle(.borderless)
                .font(.caption2)
        }
        .padding(8)
        .background(.quaternary, in: .rect(cornerRadius: 8))
    }
}
