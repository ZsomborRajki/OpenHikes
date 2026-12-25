//
//  RecordingBar.swift
//  OpenHikes
//
//  The recording screen's navigation bar: what the recording is doing in the
//  middle, and Pause or Resume and Stop on the trailing edge. In the bar,
//  because that is still on screen with the sheet at its smallest detent.
//  ``MapActivityCapsule`` stands in for it on every other screen, by the
//  owner's decision.
//
//  Each item is a view of its own, because a `.toolbar` closure is inlined
//  into the body that declares it: the phase, the clock and the distance are
//  never read in ``RecordingView``'s body.

import Foundation
import OpenHikesData
import SwiftUI

/// The bar's three items.
struct RecordingBar: ToolbarContent {
    let recorder: HikeRecorder
    /// What the idle Start goes through: see ``RecordingStartButton``.
    let entry: RecordingEntry
    let question: RecordingStopQuestion

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            RecordingBarStatus(recorder: recorder)
        }
        ToolbarItem(placement: .topBarTrailing) {
            RecordingPauseButton(recorder: recorder)
        }
        ToolbarItem(placement: .topBarTrailing) {
            RecordingBarAction(recorder: recorder, entry: entry, question: question)
        }
    }
}

/// The phase, its dot, and under them the clock and the distance.
private struct RecordingBarStatus: View {
    private static let dotSize: CGFloat = 8

    let recorder: HikeRecorder

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(recorder.phase.dotColor)
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .accessibilityHidden(true)
                Text(recorder.phase.accessibilityTitle)
                    .font(.subheadline.weight(.semibold))
            }
            RecordingClockAndDistance(recorder: recorder)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("recording-phase")
    }
}

/// The recording's clock and how far it has come, and nothing of one that
/// cannot be read. Its own view because the distance moves per fix. Drawn by
/// the bar and by the map's capsule alike.
struct RecordingClockAndDistance: View {
    let recorder: HikeRecorder

    var body: some View {
        HStack(spacing: 4) {
            if recorder.sessionStartedAt != nil {
                ActivityClock(elapsed: recorder.elapsedSeconds(), isRunning: true)
                Text(verbatim: "·").accessibilityHidden(true)
            }
            if !recorder.isJournalUnreadable {
                Text(HikeFormat.length(recorder.stats.distanceMeters))
                    .accessibilityLabel(HikeFormat.spokenLength(recorder.stats.distanceMeters))
            }
        }
    }
}

/// Pause while the recording takes fixes, Resume while it is paused, and
/// nothing otherwise, nor while a Start still waits on a location prompt with
/// no session to pause (`HikeRecorder+StartAnswer.swift`).
private struct RecordingPauseButton: View {
    let recorder: HikeRecorder

    var body: some View {
        switch recorder.phase {
        case .waitingForFix where recorder.sessionStartedAt == nil:
            EmptyView()
        case .waitingForFix, .recording:
            Button("Pause", systemImage: "pause.fill") { recorder.pause() }
        case .paused:
            Button("Resume", systemImage: "play.fill") {
                Task { await recorder.resume() }
            }
        case .idle, .recovering, .saving, .unreadableJournal, .failed:
            EmptyView()
        }
    }
}

/// Stop while there is a recording to stop, Start while there is none, and a
/// spinner while one is being recovered or saved. A failed save, and a
/// recording that cannot be read, say what they need in ``RecordingCard``.
private struct RecordingBarAction: View {
    let recorder: HikeRecorder
    let entry: RecordingEntry
    let question: RecordingStopQuestion

    var body: some View {
        switch recorder.phase {
        case .idle:
            RecordingStartButton(entry: entry)
        case .recovering, .saving:
            ProgressView()
        case .waitingForFix, .recording, .paused:
            Button("Stop", systemImage: "stop.fill") {
                Task { await question.ask() }
            }
            .prominentGlassButtonStyle()
            .tint(.red)
            .accessibilityIdentifier("recording-stop")
        case .unreadableJournal, .failed:
            EmptyView()
        }
    }
}

/// The idle screen's Start, through ``RecordingEntry`` and never the recorder
/// itself.
///
/// A row carrying another device's draft opens this screen on an idle
/// recorder, and a hiker walks a trail or records one, never both. So mid-walk
/// this asks first, as the map's button does, and *End Hike and Record* ends
/// the walk before anything records. A refused End is said by the map's alert:
/// see ``MapScreenAlerts``.
///
/// After a *Record Instead* whose start failed here, it is that handoff tried
/// again: see ``RecordingEntry/requestRecording(fromRecordingScreen:)``.
///
/// Its own view so that the walk it asks about is read here alone.
struct RecordingStartButton: View {
    let entry: RecordingEntry

    var body: some View {
        Group {
            if let trail = entry.walkToEnd {
                Menu {
                    // The menu's title, as `UIMenu` gives the map's button
                    // one.
                    Section(String(localized: "End your hike on \(trail) and start recording?")) {
                        Button("End Hike and Record", systemImage: "record.circle") {
                            entry.endWalkAndRecord()
                        }
                    }
                } label: {
                    startLabel
                }
            } else {
                Button {
                    entry.requestRecording(fromRecordingScreen: true)
                } label: {
                    startLabel
                }
            }
        }
        .menuStyle(.button)
        .prominentGlassButtonStyle()
        .tint(.red)
    }

    /// A key of its own, because French names a route's first stop « Départ »
    /// and this button « Démarrer ».
    private var startLabel: some View {
        Label(String(localized: "recording.start", defaultValue: "Start"), systemImage: "record.circle")
    }
}
