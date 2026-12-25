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
    ///
    /// The journal is written out first: with its session gone the app can be
    /// killed at any moment, and then the next launch offers what is on disk. A
    /// write the disk refuses loses nothing while the app lives, because the
    /// walk offered here is the recorder's own copy.
    func interrupt(_ ended: HKWorkoutSession, by interruption: WatchInterruption) {
        guard workout.failureEnds(ended, isRecording: phase.isActive) else { return }
        journaling { try $0.flush() }
        let wasPaused = phase == .paused
        let header = journalHeader
        let recording = WatchRecoveredRecording(
            header: header,
            accumulator: accumulator,
            wasPaused: wasPaused,
            // Not now: HealthKit can deliver this long after the session ended,
            // to an app that was suspended until then.
            lastRecordedAt: journal.lastRecordedAt ?? header.startedAt,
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
