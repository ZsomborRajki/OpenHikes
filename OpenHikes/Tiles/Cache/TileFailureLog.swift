//
//  TileFailureLog.swift
//  OpenHikes
//
//  Which tiles have failed to load, and when each may be asked for again. A
//  failure expires, because most (a busy server, a timeout, a truncated
//  response) pass without the network's reachability changing. A network-policy
//  change that restores interactive fetching clears them all, since the
//  conditions they were recorded under are gone.
//

import Algorithms
import Foundation

/// How long to wait before asking again for a tile that failed, by how many
/// times in a row it has.
nonisolated struct TileRetryPolicy: Sendable {
    static let standard = Self()

    private static let maximumRetryDelaySecs: Int = 300

    /// In consecutive-failure order; the last entry is the ceiling. The first
    /// retry is quick, because a single transient error is the common case. The
    /// ceiling is long: by the fifth failure the tile is probably absent, and
    /// asking costs the provider a request.
    var delays: [Duration] = [
        .seconds(5), .seconds(15), .seconds(45), .seconds(120), .seconds(Self.maximumRetryDelaySecs)
    ]

    /// How many failed tiles are remembered at once, or a misbehaving provider
    /// would grow this with every tile panned across.
    var maximumTrackedFailures: Int = 1024

    func delay(afterFailures failures: Int) -> Duration {
        guard let last = delays.last else { return .seconds(Self.maximumRetryDelaySecs) }
        guard failures > 0 else { return delays[0] }
        return failures <= delays.count ? delays[failures - 1] : last
    }
}

/// A bounded, self-expiring record of failed tile loads.
nonisolated struct TileFailureLog: Sendable {
    private struct Entry: Sendable {
        var failures: Int
        var retryAt: ContinuousClock.Instant
    }

    let policy: TileRetryPolicy
    private var entries: [String: Entry] = [:]

    init(policy: TileRetryPolicy = .standard) {
        self.policy = policy
    }

    var count: Int { entries.count }

    /// Whether this tile may be requested now. One that has failed waits out
    /// its backoff, and while offline waits until ``removeAll()``.
    func mayAttempt(_ key: String, at now: ContinuousClock.Instant, isOnline: Bool) -> Bool {
        guard let entry = entries[key] else { return true }
        guard isOnline else { return false }
        return now >= entry.retryAt
    }

    /// Records a failure and returns when the tile may next be tried.
    ///
    /// `notBefore` is a `Retry-After`'s deadline (``RetryAfterHeader``). It
    /// only ever pushes the retry out: a server asking for one second must not
    /// undo a backoff that has reached five minutes.
    @discardableResult mutating func recordFailure(
        _ key: String,
        at now: ContinuousClock.Instant,
        notBefore serverDeadline: ContinuousClock.Instant? = nil
    ) -> ContinuousClock.Instant {
        let failures = (entries[key]?.failures ?? 0) + 1
        var retryAt = now.advanced(by: policy.delay(afterFailures: failures))
        if let serverDeadline, serverDeadline > retryAt { retryAt = serverDeadline }
        entries[key] = Entry(failures: failures, retryAt: retryAt)
        evictIfNeeded()
        return retryAt
    }

    /// Forgets a tile that has since loaded, so a later failure starts its
    /// backoff from the beginning.
    mutating func recordSuccess(_ key: String) {
        entries.removeValue(forKey: key)
    }

    /// Forgets everything, and reports how much.
    @discardableResult mutating func removeAll() -> Int {
        let cleared = entries.count
        entries.removeAll()
        return cleared
    }

    /// When the soonest tile still waiting on its backoff becomes eligible, so
    /// the renderer can redraw then.
    ///
    /// Deadlines at or before `now` are left out: such a tile is being
    /// attempted already, and a timer for it would fire at once, redraw and arm
    /// again without end.
    func earliestRetry(after now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        entries.values.lazy.map(\.retryAt).filter { $0 > now }.min()
    }

    /// Test seam: when `key` may next be attempted, if it has failed at all.
    func retryTime(for key: String) -> ContinuousClock.Instant? {
        entries[key]?.retryAt
    }

    /// Drops the entries closest to being retried: forgetting one costs an
    /// early retry it was about to get, where one deep in its backoff would
    /// start again at five seconds. A partial selection, because this runs on
    /// every failure once the cap is reached, which is when they arrive
    /// fastest.
    private mutating func evictIfNeeded() {
        let excess = entries.count - policy.maximumTrackedFailures
        guard excess > 0 else { return }
        // On the key as well, or ties would go in `Dictionary`'s hash-seeded
        // order.
        let doomed = entries.min(count: excess) { lhs, rhs in
            lhs.value.retryAt == rhs.value.retryAt
                ? lhs.key < rhs.key
                : lhs.value.retryAt < rhs.value.retryAt
        }
        for entry in doomed { entries.removeValue(forKey: entry.key) }
    }
}
