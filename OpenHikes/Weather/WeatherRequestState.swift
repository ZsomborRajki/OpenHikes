//
//  WeatherRequestState.swift
//  OpenHikes
//
//  When the app may spend a WeatherKit request, and on what.
//
//  There is one floor for each reason to ask (``WeatherRequestReason``), and a
//  movement a floor refuses is owed. Freshness and backoff are kept by
//  ``WeatherSubject/key`` and not by position, which would make a new subject
//  of every step.
//

import Foundation
import OrderedCollections

nonisolated struct WeatherPollingPolicy: Sendable {
    static let standard = Self(
        freshnessInterval: 15 * 60,
        minimumRequestInterval: 60,
        retryDelays: [5, 30, 2 * 60, 15 * 60]
    )

    /// How long a reading counts as current, and the floor under requests for
    /// a focus or an expiry.
    let freshnessInterval: TimeInterval
    /// The floor under requests for a movement, and for the location button.
    ///
    /// Moves are minutes apart already (``LocationManager/lastMove``), but for
    /// the first after each return to the app. This keeps leaving and coming
    /// back, or pressing the button, over and over from becoming a burst of
    /// metered requests.
    let minimumRequestInterval: TimeInterval
    let retryDelays: [TimeInterval]

    func retryDelay(after failureCount: Int) -> TimeInterval {
        guard !retryDelays.isEmpty else { return freshnessInterval }
        return retryDelays[min(max(failureCount - 1, 0), retryDelays.count - 1)]
    }
}

/// Why a request is being considered, which decides how long since the last
/// one is long enough.
nonisolated enum WeatherRequestReason: Sendable {
    /// The hiker asked where they are (``WeatherFocus/focusOnHiker(at:)``).
    /// They are looking at the badge for the answer, so it is owed a newer
    /// reading than a focus is.
    case asked
    /// The reading reached its freshness deadline.
    case expiry
    /// The subject changed. A reading still fresh for the new one is enough.
    case focus
    /// The hiker moved, and the subject follows them.
    case movement
}

/// Decides when the poll may spend a request for a subject. One never asked
/// about before is asked about at once.
nonisolated struct WeatherRequestState: Sendable {
    /// How many subjects to remember. ``WeatherManager`` keeps its readings
    /// under the same limit, so that the two remember the same subjects.
    static let trackedSubjectLimit = 8

    private struct Entry: Sendable {
        var lastSuccess: Date?
        var failureCount = 0
        var nextAttempt: Date?
        /// Whether the subject has moved since the last request about it was
        /// sent, so that its reading is for where it was.
        var owesMovement = false
    }

    /// Least- to most-recently used, so the one to drop is always the first.
    private var entries: OrderedDictionary<String, Entry> = [:]

    /// Whether to ask about `key` now. `isAsking` is whether a request about
    /// it is already out, which is never repeated.
    ///
    /// **A movement that has to wait is owed.** Its floor refused it, or a
    /// request about where the subject was is still out, and either way the
    /// badge ends up with the old position's reading. So the subject comes due
    /// at the movement floor, whatever wakes the poll, until a request about
    /// where it is goes out.
    mutating func shouldRequest(
        key: String,
        reason: WeatherRequestReason,
        at now: Date,
        policy: WeatherPollingPolicy = .standard,
        isAsking: Bool = false
    ) -> Bool {
        let willRequest = Self.isDue(entries[key], for: reason, at: now, policy: policy) && !isAsking
        update(key) { entry in
            if willRequest {
                entry.owesMovement = false
            } else if reason == .movement {
                entry.owesMovement = true
            }
        }
        return willRequest
    }

    private static func isDue(
        _ entry: Entry?,
        for reason: WeatherRequestReason,
        at now: Date,
        policy: WeatherPollingPolicy
    ) -> Bool {
        guard let entry else { return true }

        // A failure's backoff holds whatever the reason. Let past it, the
        // search field and the location button would be ways to hammer a
        // service that is refusing.
        if let nextAttempt = entry.nextAttempt { return now >= nextAttempt }

        guard let lastSuccess = entry.lastSuccess else { return true }
        return now.timeIntervalSince(lastSuccess) >= Self.minimumInterval(for: reason, of: entry, policy: policy)
    }

    private static func minimumInterval(
        for reason: WeatherRequestReason,
        of entry: Entry,
        policy: WeatherPollingPolicy
    ) -> TimeInterval {
        if entry.owesMovement { return policy.minimumRequestInterval }
        return switch reason {
        case .focus, .expiry: policy.freshnessInterval
        case .movement, .asked: policy.minimumRequestInterval
        }
    }

    /// Counts a reading for `key`.
    ///
    /// `inFront` is the subject the hiker is looking at, when the answer is
    /// another's. It stays the most recently used, so that late answers cannot
    /// push out the freshness or the backoff its next request is timed by.
    mutating func recordSuccess(key: String, at now: Date, keeping inFront: String? = nil) {
        update(key, keeping: inFront) { entry in
            entry.lastSuccess = now
            entry.failureCount = 0
            entry.nextAttempt = nil
        }
    }

    /// Counts a failure for `key`, keeping `inFront` as
    /// ``recordSuccess(key:at:keeping:)`` does.
    mutating func recordFailure(
        key: String,
        at now: Date,
        policy: WeatherPollingPolicy = .standard,
        keeping inFront: String? = nil
    ) {
        update(key, keeping: inFront) { entry in
            entry.lastSuccess = nil
            entry.failureCount += 1
            entry.nextAttempt = now.addingTimeInterval(policy.retryDelay(after: entry.failureCount))
        }
    }

    /// When this subject next comes due with nothing else happening, or `nil`
    /// if it waits on no clock. At the movement floor when it owes a movement.
    ///
    /// Not mutating: asking when a subject comes due must not make it the most
    /// recently used.
    func nextEligibleDate(
        key: String,
        policy: WeatherPollingPolicy = .standard
    ) -> Date? {
        guard let entry = entries[key] else { return nil }
        if let nextAttempt = entry.nextAttempt { return nextAttempt }
        guard let lastSuccess = entry.lastSuccess else { return nil }
        return lastSuccess.addingTimeInterval(
            entry.owesMovement ? policy.minimumRequestInterval : policy.freshnessInterval
        )
    }

    /// Applies `change` to `key`'s entry and marks it used, by
    /// `OrderedDictionary+Recency.swift`'s rule.
    private mutating func update(
        _ key: String,
        keeping inFront: String? = nil,
        _ change: (inout Entry) -> Void
    ) {
        entries.updateValue(forKey: key, default: Entry(), with: change)
        entries.touch(key, keepingInFront: inFront, limit: Self.trackedSubjectLimit)
    }
}
