//
//  WatchRecordingPhase.swift
//  OpenHikesShared
//
//  Where the watch's own recording is. `WatchRecorder` alone moves it. It is
//  here and not in the watch target, which has no test bundle, so that what is
//  decided from it is under `swift test`.
//

import Foundation

public enum WatchRecordingPhase: Equatable, Sendable {
    /// Reading the journal the last process left, at launch and each time
    /// an unreadable one is asked for again. Start waits on it. Not
    /// ``saving``: leaving that for `.idle` plays the haptic of a save.
    case checkingJournal
    /// Shown to the hiker as it is, so each site words it with
    /// `String(localized:)`: a bare literal here never reaches the String
    /// Catalog.
    case failed(String)
    case idle
    /// A recording nobody stopped, waiting for the hiker to say what
    /// becomes of it: one whose workout session ended `by` something, or,
    /// with `nil` there, one the last process never finished.
    ///
    /// `continueRefusal` is why the last Continue could not start. It is in
    /// the phase so that leaving the phase drops it.
    case interrupted(
        WatchRecoveredRecording,
        by: WatchInterruption? = nil,
        continueRefusal: WatchContinueRefusal? = nil
    )
    case paused
    /// Asking for location and Health permission, for as long as the hiker
    /// takes to answer. Nothing is timed yet: see ``WatchRecordingClock``.
    case preparing
    case recording
    /// Stopped, and the walk is on disk waiting for the phone.
    case saved(WatchRecordedWalk)
    /// Stopped, and the walk is being written to the disk queue, off the
    /// main actor. It is called kept only once it has landed.
    case saving
    /// A journal that could not be read. It may be the only copy of a walk,
    /// so Start waits until it reads or the hiker throws it away.
    case unreadableJournal
    /// Stopped, and the walk could not be written. This may be the only copy
    /// of it, so nothing starts over it until a Try Again writes it or a
    /// Discard throws it away.
    case unsaved(WatchRecordedWalk)

    public var isActive: Bool {
        switch self {
        case .recording, .paused: true
        case .idle, .preparing, .saving, .checkingJournal, .saved, .unsaved, .interrupted, .unreadableJournal,
            .failed: false
        }
    }

    /// Whether Start may begin a recording from here.
    public var canStart: Bool {
        switch self {
        case .idle, .saved, .failed: true
        // `.preparing` waits on a permission prompt, and a second tap
        // before it is answered would start a second `HKWorkoutSession` and
        // leak the first. The others would reset the accumulator, or start
        // a journal, over what may be the only copy of a walk.
        case .preparing, .recording, .paused, .saving, .checkingJournal, .unsaved, .interrupted,
            .unreadableJournal: false
        }
    }

    public var continueRefusal: WatchContinueRefusal? {
        guard case .interrupted(_, _, let refusal) = self else { return nil }
        return refusal
    }
}
