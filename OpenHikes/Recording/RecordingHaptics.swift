//
//  RecordingHaptics.swift
//  OpenHikes
//
//  What a recording feels like in a pocket: one `sensoryFeedback` on
//  `HikeRecorder.phase`, and none in a button's action, which would fire for
//  the tap and not for whether the recorder agreed.
//
//  At the root, in `OpenHikesView`'s background, because the map's capsule
//  controls a recording from any screen. A `View` and not a modifier, or
//  `phase` would become an input of the root's body (*Render isolation, in
//  practice* in `AGENTS.md`).
//
//  Gated on no setting: see ``HapticMoment``.

import OpenHikesShared
import SwiftUI

extension HikeRecorder.Phase {
    /// This recorder's phase in the terms ``HapticMoment/walk(from:to:)``
    /// speaks, which the watch's recorder answers to as well. `waitingForFix`
    /// is the watch's `preparing`, and `saving` is what tells kept from thrown
    /// away.
    var hapticWalkState: HapticWalkState {
        switch self {
        case .idle: .idle
        case .recovering: .recovering
        case .waitingForFix: .preparing
        case .recording: .running
        case .paused: .paused
        case .saving: .saving
        case .unreadableJournal, .failed: .failed
        }
    }
}

/// Plays the walk's moments, and draws nothing. In a `.background`, because a
/// `sensoryFeedback` fires only in the hierarchy.
struct RecordingHaptics: View {
    let recorder: HikeRecorder

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .sensoryFeedback(trigger: recorder.phase) { old, new in
                HapticMoment.walk(
                    from: old.hapticWalkState,
                    to: new.hapticWalkState
                )?.feedback
            }
    }
}
