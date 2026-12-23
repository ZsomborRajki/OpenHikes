//
//  TileRetryAdvice.swift
//  OpenHikes
//
//  When a tile server has said how long to stay away, with a `Retry-After` on a
//  429 or a 503.
//
//  Not a second backoff: what a server asks for is a floor under
//  ``TileFailureLog``'s own delay, so nothing here makes the client more eager.
//
//  A deadline is kept for the URL that was refused, not for the tile. Two
//  styles can ask one URL, since OpenStreetMap's raster template is both the
//  comparison style and the fallback of the vector one, and the OpenHikes tile
//  server asked ahead of that fallback is not the server that refused.
//

import Algorithms
import Foundation
import Synchronization

/// Reads `Retry-After` off a response.
nonisolated enum RetryAfterHeader {
    static let name = "Retry-After"

    static let tooManyRequests = 429
    static let serviceUnavailable = 503

    /// The statuses whose `Retry-After` is honored. A 404 or a 500 may carry
    /// one too, but neither says anything about this client's request rate.
    static let honoredStatusCodes: Set<Int> = [tooManyRequests, serviceUnavailable]

    /// Longest delay honored. A header asking for a day, or a misread date,
    /// must not take a tile off the map until the app is relaunched.
    static let maximumDelay: Duration = .seconds(15 * 60)

    /// How long `value` asks the client to wait, or `nil` when it asks for
    /// nothing usable, a delay of zero or a date already past included.
    ///
    /// RFC 9110 allows delta-seconds and an HTTP-date. Of the latter only the
    /// IMF-fixdate form is read: the other two are obsolete.
    static func delay(from value: String, now: Date = Date()) -> Duration? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        if let seconds = Int(trimmed) {
            return clamped(.seconds(seconds))
        }
        guard let date = httpDate(trimmed) else { return nil }
        let interval = date.timeIntervalSince(now)
        guard interval.isFinite else { return nil }
        return clamped(.seconds(interval))
    }

    /// The advice in `response`, if it is a status that carries any.
    static func delay(from response: HTTPURLResponse, now: Date = Date()) -> Duration? {
        guard honoredStatusCodes.contains(response.statusCode),
              let value = response.value(forHTTPHeaderField: name)
        else { return nil }
        return delay(from: value, now: now)
    }

    private static func clamped(_ delay: Duration) -> Duration? {
        guard delay > .zero else { return nil }
        return min(delay, maximumDelay)
    }

    /// The IMF-fixdate reader. A parse strategy and not a `Date.FormatStyle`,
    /// because this is a wire format, the same in every locale. `GMT`, `UTC`
    /// and `+0000` are read, and any other named zone is refused.
    private static let imfFixdate = Date.ParseStrategy(
        format: """
        \(weekday: .abbreviated), \(day: .twoDigits) \(month: .abbreviated) \
        \(year: .padded(4)) \
        \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\
        \(minute: .twoDigits):\(second: .twoDigits) \
        \(timeZone: .specificName(.short))
        """,
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: .gmt,
        isLenient: false
    )

    /// Matched whole, because `parse(_:)` stops as soon as it has a date and
    /// would take one with anything after it.
    private static func httpDate(_ value: String) -> Date? {
        value.wholeMatch(of: imfFixdate)?.output
    }
}

/// The deadlines servers have asked for, by the URL they refused. Bounded,
/// because a provider having a bad afternoon refuses every tile panned across.
///
/// Two stores, because this is written and read under the cache's lock. The
/// dictionary answers a key at once; the sorted array finds what is due by
/// bisection and evicts from the front. An array rather than a `Heap`, measured
/// at 512 keys: popping a batch due together held the lock for a quarter of a
/// millisecond, where the array drops it in one move.
nonisolated struct TileRetryAdvice: Sendable {
    /// Ceiling on how many deadlines are remembered at once.
    static let maximumTrackedKeys = 512

    /// One deadline in the sorted index, ordered by when it comes due and then
    /// by key, so ties never go in a hash-seeded order.
    private struct Expiry: Comparable, Sendable {
        let deadline: ContinuousClock.Instant
        let key: String

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.deadline == rhs.deadline ? lhs.key < rhs.key : lhs.deadline < rhs.deadline
        }
    }

    private var deadlines: [String: ContinuousClock.Instant] = [:]
    /// Exactly the entries of ``deadlines``, soonest first.
    private var expiries: [Expiry] = []

    var count: Int { deadlines.count }

    /// For a suite to hold the index to the table.
    var indexedCount: Int { expiries.count }

    /// Records that `key` may not be asked for before `notBefore`, keeping the
    /// later of that and what is already recorded.
    mutating func record(
        _ key: String,
        notBefore: ContinuousClock.Instant,
        at now: ContinuousClock.Instant
    ) {
        prune(at: now)
        if let existing = deadlines[key] {
            guard existing < notBefore else { return }
            remove(Expiry(deadline: existing, key: key))
        }
        deadlines[key] = notBefore
        let entry = Expiry(deadline: notBefore, key: key)
        expiries.insert(entry, at: position(of: entry))
        evictIfNeeded()
    }

    /// The deadline still standing for `key`, if a server named one.
    func deadline(for key: String, at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard let deadline = deadlines[key], deadline > now else { return nil }
        return deadline
    }

    /// Where `entry` is in the index, or would go.
    private func position(of entry: Expiry) -> Int {
        expiries.partitioningIndex { !($0 < entry) }
    }

    private mutating func remove(_ entry: Expiry) {
        let index = position(of: entry)
        guard index < expiries.endIndex, expiries[index] == entry else {
            assertionFailure("the index holds every entry of the table")
            return
        }
        expiries.remove(at: index)
    }

    /// Drops every entry due at `now`. Removing a key measured about twice what
    /// inserting one does, so past a third of the index the table is rebuilt
    /// from the keys still standing.
    private mutating func prune(at now: ContinuousClock.Instant) {
        let due = expiries.partitioningIndex { $0.deadline > now }
        guard due > 0 else { return }
        if 2 * due <= expiries.count - due {
            for entry in expiries[..<due] { deadlines.removeValue(forKey: entry.key) }
        } else {
            var standing = [String: ContinuousClock.Instant](minimumCapacity: expiries.count - due)
            for entry in expiries[due...] { standing[entry.key] = entry.deadline }
            deadlines = standing
        }
        expiries.removeFirst(due)
    }

    /// Drops the entries closest to coming due, as ``TileFailureLog`` does.
    private mutating func evictIfNeeded() {
        while expiries.count > Self.maximumTrackedKeys {
            deadlines.removeValue(forKey: expiries.removeFirst().key)
        }
    }
}

nonisolated extension TileCache {

    /// Files what `response` to a request for `url` asked for. Kept on the
    /// cache rather than returned, because a fetch is shared between the map
    /// and a download.
    func recordRetryAdvice(from response: HTTPURLResponse, for url: URL) {
        guard let delay = RetryAfterHeader.delay(from: response) else { return }
        let now = ContinuousClock.now
        retryAdvice.withLock { $0.record(url.absoluteString, notBefore: now.advanced(by: delay), at: now) }
    }

    /// When a server last said `url` may be asked for again, if that has not
    /// passed. Not consumed by the read: two renderers can draw the same
    /// provider.
    func retryDeadline(for url: URL) -> ContinuousClock.Instant? {
        retryAdvice.withLock { $0.deadline(for: url.absoluteString, at: .now) }
    }

    /// The deadline a renderer's backoff for `key` takes as its floor. None for
    /// a provider drawn from vector tiles: a load of one asks the OpenHikes
    /// tile server first, and meets its template's deadline only on the way to
    /// it, so the tile is drawn as soon as that server can draw it.
    func retryDeadline(forKey key: String, url: URL) -> ContinuousClock.Instant? {
        isDrawnFromVectorTiles(key) ? nil : retryDeadline(for: url)
    }
}
