//
//  WatchRecordingClock.swift
//  OpenHikesShared
//
//  When a watch recording began, and from when its fixes count, decided
//  without a watch.
//
//  ## The clock starts when the recording does
//
//  Start asks for location and then for Health before anything is recorded,
//  and the first time each is a prompt the hiker can take as long as they
//  like over. The recorder used to read the clock as Start was pressed and
//  then wait on the prompts, so the start it wrote into the journal and the
//  walk was the tap. The phone dates the hike from that start, names it from
//  it, and begins the walk's Health workout at it, so every one of them
//  counted however long the hiker spent reading the prompts: minutes nothing
//  was recording (#1715). The fix window opened at the tap too, and a fix the
//  following feed took while a prompt was up could be the walk's first.
//
//  So a new recording's clock is read once the prompts are answered and the
//  recording can begin, never before, and that one moment is the walk's
//  start, the window's opening and the workout session's start.
//
//  ## A recording carried on keeps its start
//
//  Continue after an interruption carries on a recording that has already
//  begun. Its start is the one its journal's header holds, however long the
//  prompts it asks again take, and its window opens at the break, as at any
//  resume: the time the process was gone is a pause — see
//  ``RecordingFixWindow`` and ``WatchRecoveredRecording``.
//
//  ## Why it is here
//
//  *The watch app* in the repository instructions: there is no watch test
//  bundle, so the order is pushed down to where `swift test` reaches it. The
//  prompts and the clock are handed in, which is what lets a suite answer a
//  prompt late and see when the clock was read.
//

import Foundation

/// When a watch recording began, and the window its fixes are admitted by.
public struct WatchRecordingClock: Sendable, Equatable {
    /// When the recording began: its journal's header, the walk the phone is
    /// sent, the hike's date and the start of its Health workout.
    public let startedAt: Date
    /// Admits the fixes of the leg now beginning — see ``RecordingFixWindow``.
    public let window: RecordingFixWindow

    /// A recording that has already begun, carried on at `date`: the start
    /// its journal holds, and a window opened at the break rather than at
    /// that start, since nothing observed the ground in between.
    public init(continuing header: WatchRecordingJournalHeader, at date: Date) {
        startedAt = header.startedAt
        window = RecordingFixWindow(opensAt: date)
    }

    private init(startingAt date: Date) {
        startedAt = date
        window = RecordingFixWindow(opensAt: date)
    }

    /// A new recording's clock, read once `permission` has answered, or `nil`
    /// when it answered no.
    ///
    /// - Parameters:
    ///   - permission: asks for everything a recording needs and answers
    ///     whether it may begin. On a watch that is the location and Health
    ///     prompts, which wait on the hiker.
    ///   - now: the clock, read after `permission` answers and only then.
    public static func starting(
        after permission: () async -> Bool,
        now: () -> Date = Date.init
    ) async -> Self? {
        guard await permission() else { return nil }
        return Self(startingAt: now())
    }
}
