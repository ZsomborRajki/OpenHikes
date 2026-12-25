//
//  WatchRecorder+Interruption.swift
//  OpenHikesWatch
//
//  A recording whose workout session ended with nobody pressing Stop: see
//  ``WatchInterruption``. Apart from `WatchRecorder.swift` for that file's
//  length.
//

import Foundation
import HealthKit
import OpenHikesShared

extension WatchRecorder.Phase {
    /// Whether there is, or may be, a walk here that is not on the disk queue
    /// yet: see ``WatchRecordPanels``. While one is written or read as well, or
    /// a Try Again that fails would take its panel away and bring it back.
    var holdsUnkeptWalk: Bool {
        switch self {
        case .saving, .checkingJournal, .unsaved, .interrupted, .unreadableJournal: true
        case .idle, .preparing, .recording, .paused, .saved, .failed: false
        }
    }

    var continueRefusal: WatchContinueRefusal? {
        guard case .interrupted(_, _, let refusal) = self else { return nil }
        return refusal
    }
}

extension WatchRecorder {
    /// Whether the walk a Discard would throw away may be on the phone, or on
    /// its way there. Nothing observes it, and no panel has to: it changes only
    /// as a recording starts.
    var mayBeKept: Bool { journal.isAsFound }

    /// Ends the recording `ended` was keeping up, if it still is, and leaves
    /// its walk for the hiker to answer for.
    func interrupt(_ ended: HKWorkoutSession, by interruption: WatchInterruption) {
        guard workout.failureEnds(ended, isRecording: phase.isActive) else { return }
        let wasPaused = phase == .paused
        // Before anything is let go of or shown: see
        // ``WatchRecordingJournalWriter/handOver(_:under:wasPaused:wasAutoPaused:)``.
        let recording = journal.handOver(
            accumulator,
            under: journalHeader,
            wasPaused: wasPaused,
            wasAutoPaused: isAutoPaused
        )
        letGoOfFeedAndSession()
        switch WatchInterruptedWalk(recording) {
        case .offered(let recording):
            phase = .interrupted(recording, by: interruption)
        case .nothingWalked:
            closeJournal()
            phase = .failed(interruption.words)
        }
        // After the phase, because a map gets no receiver while one is active.
        onRecordingEnded?(wasPaused)
    }
}
