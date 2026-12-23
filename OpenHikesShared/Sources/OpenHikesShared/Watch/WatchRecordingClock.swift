//
//  WatchRecordingClock.swift
//  OpenHikesShared
//
//  When a watch recording began, and from when its fixes count.
//
//  Start asks for location and then for Health, and a hiker can take minutes
//  over the prompts. So the clock is read once they are answered, never before,
//  and that one moment is the walk's start, the window's opening and the
//  workout session's start. Read as Start is pressed, it would date the hike,
//  and its Health workout, from time nothing recorded.
//
//  A recording carried on after an interruption keeps the start its journal's
//  header holds, and its window opens at the break, as at any resume: see
//  ``RecordingFixWindow`` and ``WatchRecoveredRecording``.
//

import Foundation

public struct WatchRecordingClock: Sendable, Equatable {
    /// In its journal's header, the walk the phone is sent, the hike's date and
    /// its Health workout.
    public let startedAt: Date
    /// Admits the fixes of the leg now beginning.
    public let window: RecordingFixWindow

    /// A recording that has already begun, carried on at `date`. Its window
    /// opens there and not at the start, since nothing observed the ground in
    /// between.
    public init(continuing header: WatchRecordingJournalHeader, at date: Date) {
        startedAt = header.startedAt
        window = RecordingFixWindow(opensAt: date)
    }

    private init(startingAt date: Date) {
        startedAt = date
        window = RecordingFixWindow(opensAt: date)
    }

    /// A new recording's clock, or `nil` when `permission` answered no.
    ///
    /// - Parameters:
    ///   - permission: asks for everything a recording needs, waiting on the
    ///     hiker, and answers whether it may begin.
    ///   - now: the clock, read after `permission` answers and only then.
    public static func starting(
        after permission: () async -> Bool,
        now: () -> Date = Date.init
    ) async -> Self? {
        guard await permission() else { return nil }
        return Self(startingAt: now())
    }
}
