//
//  OpenHikesModel+Weather.swift
//  OpenHikes
//
//  Keeping ``WeatherManager`` current for whatever the badge is about
//  (``WeatherFocus/subject``). Its requests are ruled by
//  ``WeatherRequestState`` and ``WeatherPollingPolicy``; this is the loop.
//
//  **A launch.** The badge starts on the stored reading
//  (``WeatherManager/restoreLastReading()``) with no subject behind it, until
//  the first fix makes the hiker the subject.
//
//  **A request runs beside the loop, not in it.** Awaited, one trail's stalled
//  forecast would keep another from the badge. The requests are children of a
//  task group around the loop, so canceling the poll cancels them at once.
//
//  **An answer is counted by the next pass, whatever woke it.** `merge` hands
//  its streams' elements over in no order between them, so an answer carried
//  in its wake could be counted after a later ask. The request leaves it in an
//  inbox in the turn its reading reaches the badge.
//
//  **A canceled poll takes no more passes.** `merge` can have handed over a
//  wake before the cancel, and a canceled request's answer says nothing:
//  counted as a failure, it would clear the badge and the widget's reading.
//

import AsyncAlgorithms
import CoreLocation
import Foundation

/// Why the loop woke. Apart from ``WeatherRequestReason``, because "the hiker
/// moved" has to be applied to the focus before anything is asked about it.
private enum WeatherWake: Sendable {
    /// A request came back and left its answer in the ``WeatherAnswerInbox``.
    case answered
    /// The hiker asked where they are, which often leaves the subject as it
    /// was, so it is heard on its own. Carries the key of the subject the ask
    /// was about, which a search or a selection may have replaced by now. See
    /// ``WeatherFocus/focusOnHiker(at:)``.
    case asked(String)
    case expiry
    case focus
    case movement
    case session
}

/// What one request came back with, for the loop to record against its
/// subject.
private struct WeatherAnswer: Sendable {
    let key: String
    let succeeded: Bool
    let at: Date
}

/// The answers that have landed since the loop last counted them: see *An
/// answer is counted by the next pass* in this file's header.
private final class WeatherAnswerInbox {
    private var landed: [WeatherAnswer] = []

    func put(_ answer: WeatherAnswer) {
        landed.append(answer)
    }

    /// Every answer put here since the last take, oldest first.
    func take() -> [WeatherAnswer] {
        defer { landed.removeAll() }
        return landed
    }
}

extension OpenHikesModel {
    /// Whether the hiker is out in the weather, and on what: the gate on the
    /// severe-weather banner.
    var weatherAlertSession: WeatherAlertSession {
        if hikeRecorder.isActive { return .recording }
        if let hikeID = walkSession.walkedHikeID { return .walking(hikeID: hikeID) }
        return .browsing
    }

    func pollWeather(policy: WeatherPollingPolicy = .standard) async {
        var state = WeatherRequestState()
        let (dueDates, dueDatesContinuation) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let (answers, answersContinuation) = AsyncStream<Void>.makeStream()
        let inbox = WeatherAnswerInbox()
        var dueTask: Task<Void, Never>?
        // The subjects whose request is out: one each, so a subject the hiker
        // comes back to while its forecast is on its way is not asked twice.
        var asking: Set<String> = []
        defer {
            dueTask?.cancel()
            dueDatesContinuation.finish()
            answersContinuation.finish()
        }

        // Nested because `merge` takes at most three. The session is
        // de-duplicated because `isActive` reads the recorder's phase, and a
        // pause or a resume is not a session starting. An ask that moved the
        // subject wakes the loop twice, in either order, and the second pass
        // finds the request the first one sent already out.
        let wakes = merge(
            weatherFocus.subjects.map { _ in WeatherWake.focus },
            merge(
                observedValues { self.locationManager.lastMove }.map { _ in WeatherWake.movement },
                answers.map { _ in WeatherWake.answered }
            ),
            merge(
                dueDates.map { _ in WeatherWake.expiry },
                weatherFocus.asks().map { WeatherWake.asked($0) },
                observedValues { self.weatherAlertSession }
                    .removeDuplicates()
                    .map { _ in WeatherWake.session }
            )
        )

        // Canceled, a request's answer reaches nothing: see
        // ``WeatherManager/update(for:inFront:)``.
        await withDiscardingTaskGroup { requests in
            // See *A canceled poll* in this file's header.
            for await wake in wakes where !Task.isCancelled {
                // Before anything else, whatever this wake is.
                countAnswers(in: inbox, into: &state, asking: &asking, policy: policy)
                if case .answered = wake {
                    // A fresh reading for the subject on the badge is as much
                    // news to a hiker out in the weather as a focus is.
                    await weatherManager.announceStandingAlerts(during: weatherAlertSession)
                    rearm(&dueTask, for: state, policy: policy, unlessAsking: asking, onDue: dueDatesContinuation)
                    continue
                }
                // A session starting or ending changes whose weather the
                // badge is, not whether it is current — nothing to fetch.
                guard let reason = wake.requestReason else {
                    await weatherManager.announceStandingAlerts(during: weatherAlertSession)
                    continue
                }

                // Before the subject is read, so a movement asks about where
                // the hiker is now. A movement that leaves a searched place or
                // a distant trail unchanged waits for the reading's deadline.
                if isOvertaken(wake) { continue }

                guard let subject = weatherFocus.subject else {
                    clearBadgeIfRecordingDroppedItsSubject()
                    dueTask?.cancel()
                    continue
                }
                let key = subject.key
                let isAsking = asking.contains(key)
                let willRequest = state
                    .shouldRequest(key: key, reason: reason, at: .now, policy: policy, isAsking: isAsking)
                // Every pass, not only the ones that fetch: this carries a
                // changed subject to the badge, and decides between a spinner
                // and a plain "unavailable". A request already out is a
                // forecast on its way.
                weatherManager.focus(on: subject, willRequest: willRequest || isAsking)

                if willRequest {
                    asking.insert(key)
                    requests.addTask(operation: request(for: subject, into: inbox, waking: answersContinuation))
                }
                // Every pass too: a cached reading is news to a hiker who has
                // just started recording.
                await weatherManager.announceStandingAlerts(during: weatherAlertSession)
                rearm(&dueTask, for: state, policy: policy, unlessAsking: asking, onDue: dueDatesContinuation)
            }
            // A loop that ended has no use for an answer, and the group would
            // wait for every one.
            requests.cancelAll()
        }
    }

    /// Whether `wake` has nothing left to say about the subject in front: a
    /// move that left it as it was, or an ask about a subject since replaced,
    /// which has a wake of its own.
    private func isOvertaken(_ wake: WeatherWake) -> Bool {
        switch wake {
        case .movement: !subjectFollowedTheHiker()
        case .asked(let key): weatherFocus.subject?.key != key
        case .answered, .expiry, .focus, .session: false
        }
    }

    /// Whether the hiker's position moved the subject: they went far enough,
    /// and the subject is one that follows them — see
    /// ``WeatherFocus/hikerMoved(to:)``.
    private func subjectFollowedTheHiker() -> Bool {
        guard let coordinate = locationManager.lastMove?.coordinate else { return false }
        return weatherFocus.hikerMoved(to: coordinate)
    }

    /// Clears the badge where a recording that began before any fix has
    /// dropped its subject (``WeatherFocus/pinToHiker(at:)``). A launch nobody
    /// has focused yet has none either, but its badge is drawing the stored
    /// reading, which stays.
    private func clearBadgeIfRecordingDroppedItsSubject() {
        guard weatherFocus.isPinnedToHiker else { return }
        weatherManager.focus(on: nil, willRequest: false)
    }

    /// A request about `subject`, for the loop to run beside it.
    ///
    /// Nothing may be awaited between ``WeatherManager/update(for:inFront:)``
    /// and the inbox: whatever the hiker does once they see the reading has to
    /// reach a pass that has counted it.
    private func request(
        for subject: WeatherSubject,
        into inbox: WeatherAnswerInbox,
        waking answers: AsyncStream<Void>.Continuation
    ) -> @MainActor @Sendable () async -> Void {
        { [weatherManager, weatherFocus] in
            let succeeded = await weatherManager.update(for: subject, inFront: weatherFocus.subject)
            inbox.put(WeatherAnswer(key: subject.key, succeeded: succeeded, at: .now))
            answers.yield()
        }
    }

    /// Counts every answer that has landed in `inbox`, each against its own
    /// subject, and takes it off the requests that are out.
    private func countAnswers(
        in inbox: WeatherAnswerInbox,
        into state: inout WeatherRequestState,
        asking: inout Set<String>,
        policy: WeatherPollingPolicy
    ) {
        for answer in inbox.take() {
            asking.remove(answer.key)
            record(answer, in: &state, policy: policy)
        }
    }

    /// Counts `answer` against its subject's freshness or backoff, keeping the
    /// subject in front the most recently used, whose deadline
    /// ``rearm(_:for:policy:unlessAsking:onDue:)`` arms next.
    ///
    /// Then it settles the badge: a focus that landed while the request was
    /// out drew a spinner for an answer that may have been kept without
    /// showing.
    private func record(
        _ answer: WeatherAnswer,
        in state: inout WeatherRequestState,
        policy: WeatherPollingPolicy
    ) {
        let inFront = weatherFocus.subject
        if answer.succeeded {
            state.recordSuccess(key: answer.key, at: answer.at, keeping: inFront?.key)
        } else {
            state.recordFailure(key: answer.key, at: answer.at, policy: policy, keeping: inFront?.key)
        }
        guard let subject = inFront, subject.key == answer.key else { return }
        weatherManager.focus(on: subject, willRequest: false)
    }

    /// Wakes the loop when the subject on the badge comes due, and for no
    /// other. Not while its request is out: the answer re-arms it, and a
    /// deadline already past would wake the loop for nothing.
    private func rearm(
        _ dueTask: inout Task<Void, Never>?,
        for state: WeatherRequestState,
        policy: WeatherPollingPolicy,
        unlessAsking asking: Set<String>,
        onDue continuation: AsyncStream<Void>.Continuation
    ) {
        dueTask?.cancel()
        guard let key = weatherFocus.subject?.key, !asking.contains(key),
              let due = state.nextEligibleDate(key: key, policy: policy) else { return }
        dueTask = Task {
            try? await Task.sleep(until: .now + .seconds(max(0, due.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            continuation.yield(())
        }
    }
}

private extension WeatherWake {
    /// `nil` for a wake that is not a reason to ask WeatherKit anything.
    var requestReason: WeatherRequestReason? {
        switch self {
        case .asked: .asked
        case .expiry: .expiry
        case .focus: .focus
        case .movement: .movement
        case .answered, .session: nil
        }
    }
}
