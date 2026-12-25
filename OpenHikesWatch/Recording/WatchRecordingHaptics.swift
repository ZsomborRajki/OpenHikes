//
//  WatchRecordingHaptics.swift
//  OpenHikesWatch
//
//  What a walk feels like on a wrist, under a sleeve or not.
//
//  Both recorders answer one table, ``HapticMoment/walk(from:to:)``, so Pause
//  feels like Pause on either device. A line per case and nothing else here:
//  what could be got wrong is in that table, where `HapticWalkStateTests`
//  reaches it, and in ``HapticMoment/refusedContinue(from:to:)``.
//
//  Played at the root, as the phone's are: a recording can end by itself with a
//  trail's map on screen, which says nothing of it.
//

import OpenHikesShared
import SwiftUI

extension WatchRecorder.Phase {
    var hapticWalkState: HapticWalkState {
        switch self {
        case .idle: .idle
        // Asking for location and Health: the same news as the phone's
        // `waitingForFix`.
        case .preparing: .preparing
        case .recording: .running
        case .paused: .paused
        // Silent, since Stop is the hiker's own press. The `finished` or
        // `failed` that follows is the news.
        case .saving: .saving
        // Found at launch, as `interrupted` is.
        case .checkingJournal: .idle
        // The watch stops on a screen showing the walk, which the phone never
        // does.
        case .saved: .finished
        case .interrupted(_, let interruption, _): .interrupted(by: interruption)
        // Found at launch, so there is no moment to feel.
        case .unreadableJournal: .idle
        // A walk that could not be written is still on the screen, and a hiker
        // who pressed Stop and dropped their wrist has to go back to it.
        case .unsaved, .failed: .failed
        }
    }
}

/// Plays the moments of the watch's own recording, and draws nothing. A `View`,
/// so that the root does not read the phase.
struct RecordingHaptics: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .sensoryFeedback(trigger: model.recorder.phase) { old, new in
                let moment = HapticMoment.refusedContinue(from: old.continueRefusal, to: new.continueRefusal)
                    ?? HapticMoment.walk(from: old.hapticWalkState, to: new.hapticWalkState)
                return moment?.feedback
            }
    }
}

extension WatchPhoneRecording.State {
    /// The phone's recording, for the remote panel. What is felt there is the
    /// phone's answer, which arrives as a state, not the tap that asked.
    var hapticWalkState: HapticWalkState {
        switch self {
        case .idle: .idle
        case .recording: .running
        case .paused: .paused
        }
    }
}
