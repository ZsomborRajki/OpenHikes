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

extension WatchRecorder {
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
