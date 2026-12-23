//
//  WatchWorkoutOwnership.swift
//  OpenHikesShared
//
//  Which workout session, and which of its builders, the watch's recording
//  holds, and so which of HealthKit's callbacks speak for it.
//
//  `WatchRecorder` is the delegate of every session it starts, and HealthKit
//  calls it on its own queue, after the fact. A session ended at Stop can still
//  report a failure once the next walk has started, and its discarded builder
//  can still hand over a heart rate. So each callback is weighed against the
//  session or builder it names.
//
//  A failure stops the recording on a task, and before that runs the hiker can
//  press Stop and start another walk. So the question is asked again when the
//  stop runs, on the main actor and in the same turn as the stop's first step.
//

import Foundation

/// The workout session and live builder a recording holds. Generic, so that a
/// suite can hand in its own and HealthKit stays out of this package.
public struct WatchWorkoutOwnership<Session: AnyObject, Builder: AnyObject> {
    public private(set) var session: Session?
    public private(set) var builder: Builder?

    public init() {
        session = nil
        builder = nil
    }

    /// Makes a session and its builder the recording's, whether just started or
    /// handed back by HealthKit after a crash.
    public mutating func attach(_ session: Session, builder: Builder) {
        self.session = session
        self.builder = builder
    }

    /// Lets the held pair go and hands it back to be ended. Neither speaks for
    /// any recording from here on.
    public mutating func release() -> (session: Session, builder: Builder)? {
        defer {
            session = nil
            builder = nil
        }
        guard let session, let builder else { return nil }
        return (session, builder)
    }

    /// Whether a failure `failed` reported ends the recording: only the held
    /// session's does, and only while a recording is running or paused.
    public func failureEnds(_ failed: Session, isRecording: Bool) -> Bool {
        isRecording && session === failed
    }

    /// Whether figures a builder collected belong on the recording's screen:
    /// only the held builder's do.
    public func admitsCollection(from collector: Builder) -> Bool {
        builder === collector
    }
}
