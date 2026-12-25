//
//  WatchInterruption.swift
//  OpenHikesShared
//
//  A watch recording whose workout session ended with nobody pressing Stop:
//  why, what becomes of its walk, and what the wrist feels.
//
//  The session is what keeps the app running, so the recording ends with it.
//  That is never told as a kept hike, because the hiker walks on believing it
//  is still being recorded.
//

import Foundation

/// Why a recording ended by itself, as far as the hiker can be told.
public enum WatchInterruption: Equatable, Sendable {
    /// A workout in another app, Apple's own among them: a watch runs one at a
    /// time.
    case anotherWorkout
    /// Every other failure, and a session that ended without one. The hiker is
    /// told of no cause.
    case unexplained

    /// HealthKit's own domain and code, spelled out to keep HealthKit out of
    /// this package. The suite holds them to its constants.
    private static let healthKitDomain = "com.apple.healthkit"
    private static let anotherWorkoutSessionStarted = 8

    /// - Parameter failure: what the session failed with, or `nil` for one that
    ///   ended without a failure.
    public init(failure: (any Error)?) {
        let error = failure.map { $0 as NSError }
        let isAnotherWorkout = error?.domain == Self.healthKitDomain
            && error?.code == Self.anotherWorkoutSessionStarted
        self = isAnotherWorkout ? .anotherWorkout : .unexplained
    }
}

/// What becomes of the walk such a recording leaves.
public enum WatchInterruptedWalk: Equatable, Sendable {
    /// Nothing to keep: see ``WatchRecordedWalk/isWorthKeeping``. The hiker is
    /// told why the recording ended, and never that the hike was too short,
    /// which is Stop's answer.
    case nothingWalked
    /// The hiker says whether it is carried on, saved or discarded.
    case offered(WatchRecoveredRecording)

    public init(_ recording: WatchRecoveredRecording) {
        self = recording.finishedWalk() == nil ? .nothingWalked : .offered(recording)
    }
}

public extension HapticWalkState {
    /// A walk waiting on the hiker's answer. One found at launch, which has no
    /// `interruption`, has no moment to feel; one that has just ended by itself
    /// is a failure.
    static func interrupted(by interruption: WatchInterruption?) -> Self {
        interruption == nil ? .idle : .failed
    }
}

/// Why a Continue could not start.
public struct WatchContinueRefusal: Equatable, Sendable {
    public let words: String
    /// Each refusal is its own, so that a second press refused for the same
    /// reason is news as well.
    private let id = UUID()

    public init(_ words: String) {
        self.words = words
    }
}

public extension HapticMoment {
    /// What a Continue that could not start feels like. Not left to
    /// ``walk(from:to:)``: a refusal can come in the same turn as the press,
    /// and the walk is then seen going from interrupted to interrupted.
    static func refusedContinue(from old: WatchRecordingPhase, to new: WatchRecordingPhase) -> HapticMoment? {
        let refusal = new.continueRefusal
        return refusal == nil || refusal == old.continueRefusal ? nil : .walkFailed
    }
}
