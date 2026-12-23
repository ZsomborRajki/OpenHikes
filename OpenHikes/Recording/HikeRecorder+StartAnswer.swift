//
//  HikeRecorder+StartAnswer.swift
//  OpenHikes
//
//  A Start that is still a question. On an install that has never asked for
//  location, ``HikeRecorder/start(carrying:)`` puts up the system's prompt and
//  returns in `.waitingForFix` with no session behind it. The recording begins
//  when the hiker allows it, or never.
//
//  The phase says the walk is under way on purpose: it keeps the watch from
//  starting a second recording beside it, and any surface's Stop ends it. Two
//  things ask the difference. Siri and Control Center, which confirm a start,
//  wait for the answer. And a Pause is refused, because the session the Allow
//  makes would run under it.
//

import Foundation

extension HikeRecorder {
    /// Whether a Start has yet to become a session: the location prompt, the
    /// precision sheet or the journal is still being waited on.
    var isAwaitingStartAnswer: Bool {
        startRequested && sessionID == nil
    }

    /// Returns once a Start waiting on the hiker's answer has one: a session
    /// was made, the start failed, or it was let go of. Returns at once when
    /// none is waiting, and when the caller's task is cancelled, with the
    /// Start still waiting.
    func settleStart() async {
        while isAwaitingStartAnswer, !Task.isCancelled {
            await withTaskCancellationHandler {
                await withCheckedContinuation { startWaiters.append($0) }
            } onCancel: {
                Task { @MainActor [weak self] in self?.releaseStartWaiters() }
            }
        }
    }

    /// Wakes every ``settleStart()`` to look again. Called whenever the Start
    /// or the session changes, which is every way its answer can arrive.
    func releaseStartWaiters() {
        guard !startWaiters.isEmpty else { return }
        let waiters = startWaiters
        startWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
}
