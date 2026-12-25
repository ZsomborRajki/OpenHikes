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
//  styles can ask one URL, since OpenStreetMap's raster tiles are both the
//  comparison style and the fallback of the vector one, and the OpenHikes tile
//  server asked ahead of that fallback is not the server that refused.
//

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
/// A write goes through the whole table, about 30 µs at the limit on a Mac. An
/// index beside it is not worth keeping, because only a refused request writes.
nonisolated struct TileRetryAdvice: Sendable {
    /// Ceiling on how many deadlines are remembered at once.
    static let maximumTrackedKeys = 512

    private var deadlines: [String: ContinuousClock.Instant] = [:]

    var count: Int { deadlines.count }

    /// Records that `key` may not be asked for before `notBefore`, keeping the
    /// later of that and what is already recorded.
    mutating func record(
        _ key: String,
        notBefore: ContinuousClock.Instant,
        at now: ContinuousClock.Instant
    ) {
        deadlines = deadlines.filter { $0.value > now }
        deadlines[key] = max(notBefore, deadlines[key] ?? notBefore)
        // The soonest goes, as in ``TileFailureLog``, and by key among those
        // due together, or `Dictionary`'s hash-seeded order would choose.
        guard deadlines.count > Self.maximumTrackedKeys,
              let soonest = deadlines.min(by: { ($0.value, $0.key) < ($1.value, $1.key) })
        else { return }
        deadlines[soonest.key] = nil
    }

    /// The deadline still standing for `key`, if a server named one.
    func deadline(for key: String, at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        guard let deadline = deadlines[key], deadline > now else { return nil }
        return deadline
    }
}

nonisolated extension TileCache {

    /// Files what `response` to a request for `url` asked for. Kept on the
    /// cache rather than returned, because a fetch can be shared between
    /// callers.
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

    /// The deadline that holds back a load of `key`, and that a renderer's
    /// backoff takes as its floor. None for a provider drawn from vector tiles:
    /// a load of one asks the OpenHikes tile server first, and meets the raster
    /// server's deadline only on the way to that one, so the tile is drawn as
    /// soon as the first can draw it.
    func retryDeadline(forKey key: String) -> ContinuousClock.Instant? {
        guard !isDrawnFromVectorTiles(key), let url = TileProvider.rasterURL(forKey: key) else { return nil }
        return retryDeadline(for: url)
    }
}
