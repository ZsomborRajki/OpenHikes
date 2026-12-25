//
//  InterruptedWalkPanel.swift
//  OpenHikesWatch
//
//  What the Record screen shows for a walk nobody stopped: one whose workout
//  session ended by itself, or one the last process never finished, whether or
//  not its journal could be read.
//
//  A Discard the disk refused, or a Continue that could not start, is said on
//  the panel it was pressed on, or the button would seem broken. Only the last
//  press is answered: each takes the other's line away.
//

import Foundation
import OpenHikesShared
import SwiftUI

/// The time it stopped is said, because what is kept ends there: a Continue
/// picks up from where the hiker is now and draws no line across the gap.
struct InterruptedWalkPanel: View {
    let recovered: WatchRecoveredRecording
    /// Both as ``WatchRecorder/Phase/interrupted(_:by:continueRefusal:)`` has
    /// them.
    let interruption: WatchInterruption?
    let continueRefusal: String?

    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            Label("Hike Interrupted", systemImage: "exclamationmark.arrow.circlepath")
                .foregroundStyle(.orange)
            // At the top: under the buttons is below the fold on a small watch.
            // A refused Continue is the later news of the two.
            if let news = continueRefusal ?? interruption?.words {
                Text(news)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            Text(WidgetFormat.length(meters: recovered.accumulator.distanceMeters))
                .font(.title3.monospacedDigit())
                .accessibilityLabel(WidgetFormat.length(meters: recovered.accumulator.distanceMeters, width: .wide))
            whatIsKept
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                Task { await continueRecording() }
            } label: {
                Label("Continue", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .tint(.green)
            Button("Save Hike") { Task { await model.recorder.saveInterrupted() } }
            DiscardHikeButton(hidesRefusal: continueRefusal != nil)
        }
    }

    @ViewBuilder private var whatIsKept: some View {
        let end = recovered.lastRecordedAt
        if recovered.isWhollyOnDisk {
            Text("Recording stopped at \(end, style: .time). Everything before then is kept.")
        } else {
            Text("Recording stopped at \(end, style: .time). This watch couldn’t store it all, so save the hike now.")
        }
    }

    /// Continues, and tells VoiceOver why it could not: the reason comes up
    /// above the button, where nothing would read it out.
    private func continueRecording() async {
        await model.continueInterruptedRecording()
        guard case .interrupted(_, _, let refusal?) = model.recorder.phase else { return }
        AccessibilityNotification.Announcement(refusal).post()
    }
}

/// A walk whose journal could not be read. It is read again whenever the app
/// comes to the front and on Try Again, and Discard is the way out for one that
/// never reads.
struct UnreadableJournalPanel: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            Label("Hike Interrupted", systemImage: "exclamationmark.arrow.circlepath")
                .foregroundStyle(.orange)
            Text("This watch can’t read the interrupted hike right now. Try again, or discard it to record a new one.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") { model.recorder.checkJournalAgain() }
            DiscardHikeButton()
        }
    }
}

/// Throws away a walk that may be nowhere else, once the hiker has said so, and
/// says when the disk would not let it go.
///
/// Two views in the panel's own stack, so the panel spaces them. The dialog is
/// on the button, the one that is always there.
struct DiscardHikeButton: View {
    /// Whether another button's refusal is the panel's news now.
    var hidesRefusal = false

    @Environment(WatchModel.self) private var model
    @State private var isConfirming = false
    @State private var isRefused = false

    var body: some View {
        Button("Discard Hike", role: .destructive) { isConfirming = true }
            .confirmationDialog(
                "Discard this hike?",
                isPresented: $isConfirming,
                titleVisibility: .visible
            ) {
                Button("Discard Hike", role: .destructive) { isRefused = !model.recorder.discard() }
            } message: {
                Text("It hasn’t been saved anywhere, so it can’t be recovered.")
            }
        if isRefused, !hidesRefusal {
            Text("This watch couldn’t discard the hike. Try again later.")
                .font(.caption2)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
        }
    }
}
