//
//  TileRetryAfterTests.swift
//  OpenHikesTests
//
//  What the client does when a tile server names its own deadline, in a 429 or
//  a 503 carrying `Retry-After`. The header is a floor and never a ceiling: it
//  can push a retry out, but neither bring one forward nor stop the per-tile
//  backoff escalating underneath it (`TileRetryTests`).
//
//  `.serialized` because `StubTileProtocol`'s script is process-wide.
//

import Foundation
import MapKit
@testable import OpenHikes
import Testing

@Suite("Retry-After", .serialized)
struct TileRetryAfterTests {
    private let key = "osm/14/2638/6357@2.0"
    private let start = ContinuousClock.now
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func url() -> URL {
        guard let url = URL(string: "https://tiles.example.invalid/14/2638/6357.png") else {
            preconditionFailure("Invalid test URL")
        }
        return url
    }

    private func response(
        status: Int,
        headers: [String: String] = [:]
    ) throws -> HTTPURLResponse {
        try #require(
            HTTPURLResponse(url: url(), statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)
        )
    }

    // MARK: Reading the header

    @Test("delta-seconds is honoured")
    func deltaSecondsIsParsed() {
        #expect(RetryAfterHeader.delay(from: "120", now: now) == .seconds(120))
        #expect(RetryAfterHeader.delay(from: "  30 ", now: now) == .seconds(30), "surrounding space is not a value")
    }

    /// The other spelling RFC 9110 allows.
    @Test("an HTTP-date is honoured, relative to now")
    func httpDateIsParsed() {
        let inTwoMinutes = now.addingTimeInterval(120)
        let formatted = Self.imfFixdate(inTwoMinutes)
        #expect(RetryAfterHeader.delay(from: formatted, now: now) == .seconds(120))
    }

    /// The zone field is a name. A parser that takes `GMT` as verbatim text
    /// would refuse the other name for the same offset.
    @Test("UTC names the same zone as GMT")
    func utcSpellingIsRead() {
        let value = Self.imfFixdate(now.addingTimeInterval(120))
            .replacingOccurrences(of: "GMT", with: "UTC")
        #expect(RetryAfterHeader.delay(from: value, now: now) == .seconds(120))
    }

    /// `Date.ParseStrategy.parse` stops as soon as it has read a date, so the
    /// match has to be a whole one.
    @Test("a date with something after it is not a date")
    func trailingTextIsRefused() {
        let value = Self.imfFixdate(now.addingTimeInterval(120)) + " and change"
        #expect(RetryAfterHeader.delay(from: value, now: now) == nil)
    }

    /// Each of these would otherwise become a floor of zero, or a nonsense one.
    @Test(
        "a value that asks for nothing usable is ignored",
        arguments: ["", "   ", "0", "-30", "soon", "Fri, 99 Zzz 1999 25:61:61 GMT"]
    )
    func unusableValuesAreIgnored(value: String) {
        #expect(RetryAfterHeader.delay(from: value, now: now) == nil)
    }

    @Test("a deadline in the past is ignored")
    func pastDeadlineIsIgnored() {
        #expect(RetryAfterHeader.delay(from: Self.imfFixdate(now.addingTimeInterval(-60)), now: now) == nil)
    }

    /// A day's wait would keep a tile off the map until the app is relaunched.
    @Test("an absurd wait is clamped")
    func absurdWaitIsClamped() {
        #expect(RetryAfterHeader.delay(from: "86400", now: now) == RetryAfterHeader.maximumDelay)
        #expect(RetryAfterHeader.maximumDelay > .seconds(300), "and still longer than the policy's own ceiling")
    }

    // MARK: Which responses carry advice

    /// 429 and 503 are about this client's request rate. A 404 or a 500 is not,
    /// whatever header it carries.
    @Test("only a rate limit or an overload can park a tile", arguments: [429, 503, 500, 404, 200])
    func onlyRateLimitStatusesAreHonored(status: Int) throws {
        let refusal = try response(status: status, headers: [RetryAfterHeader.name: "90"])
        let advice = RetryAfterHeader.delay(from: refusal, now: now)
        #expect((advice != nil) == RetryAfterHeader.honoredStatusCodes.contains(status))
    }

    @Test("a rate limit with no header carries no advice")
    func rateLimitWithoutHeaderCarriesNothing() throws {
        let refusal = try response(status: RetryAfterHeader.tooManyRequests)
        #expect(RetryAfterHeader.delay(from: refusal, now: now) == nil)
    }

    // MARK: Remembering it

    @Test("a recorded deadline stands until it comes due")
    func recordedDeadlineExpiresOnItsOwn() {
        var advice = TileRetryAdvice()
        advice.record(key, notBefore: start.advanced(by: .seconds(60)), at: start)

        #expect(advice.deadline(for: key, at: start) == start.advanced(by: .seconds(60)))
        #expect(advice.deadline(for: key, at: start.advanced(by: .seconds(60))) == nil, "due is not still waiting")
        #expect(advice.deadline(for: "another", at: start) == nil)
    }

    @Test("a later deadline wins over an earlier one")
    func theLaterDeadlineWins() {
        var advice = TileRetryAdvice()
        advice.record(key, notBefore: start.advanced(by: .seconds(300)), at: start)
        advice.record(key, notBefore: start.advanced(by: .seconds(10)), at: start)

        #expect(advice.deadline(for: key, at: start) == start.advanced(by: .seconds(300)))
    }

    @Test("the table is bounded")
    func tableIsBounded() {
        var advice = TileRetryAdvice()
        for index in 0..<(TileRetryAdvice.maximumTrackedKeys + 50) {
            advice.record("osm/14/\(index)/6357@2.0", notBefore: start.advanced(by: .seconds(60)), at: start)
        }
        #expect(advice.count == TileRetryAdvice.maximumTrackedKeys)

        // Due entries are dropped as the next one arrives.
        advice.record(key, notBefore: start.advanced(by: .seconds(600)), at: start.advanced(by: .seconds(120)))
        #expect(advice.count == 1)
    }

    /// A deadline pushed out has to move its key's entry in the sorted index,
    /// or the index grows with every extension.
    @Test("repeated extensions of one deadline keep the index to the table")
    func extensionsKeepTheIndexToTheTable() {
        var advice = TileRetryAdvice()
        for second in 1...5000 {
            advice.record(key, notBefore: start.advanced(by: .seconds(second)), at: start)
        }

        #expect(advice.count == 1)
        #expect(advice.indexedCount == 1)
        #expect(advice.deadline(for: key, at: start) == start.advanced(by: .seconds(5000)))
    }

    /// An entry left behind in the index would take the key with it when it
    /// came due. The other deadlines keep the one due few enough to be taken
    /// out on its own, rather than by building the table again.
    @Test("the deadline a key was pushed out from does not expire it")
    func aReplacedDeadlineDoesNotExpireItsKey() {
        var advice = TileRetryAdvice()
        advice.record(key, notBefore: start.advanced(by: .seconds(10)), at: start)
        advice.record(key, notBefore: start.advanced(by: .seconds(600)), at: start)
        for index in 0..<4 {
            advice.record("standing/\(index)", notBefore: start.advanced(by: .seconds(500)), at: start)
        }

        advice.record("another", notBefore: start.advanced(by: .seconds(400)), at: start.advanced(by: .seconds(20)))

        #expect(advice.count == 6)
        #expect(advice.indexedCount == 6)
        #expect(advice.deadline(for: key, at: start.advanced(by: .seconds(20))) == start.advanced(by: .seconds(600)))
    }

    @Test("the deadline a key was pushed out from does not evict it")
    func aReplacedDeadlineDoesNotEvictItsKey() {
        var advice = TileRetryAdvice()
        advice.record(key, notBefore: start.advanced(by: .seconds(10)), at: start)
        advice.record(key, notBefore: start.advanced(by: .seconds(600)), at: start)
        for index in 0..<TileRetryAdvice.maximumTrackedKeys {
            advice.record("osm/14/\(index)/6357@2.0", notBefore: start.advanced(by: .seconds(300)), at: start)
        }

        #expect(advice.count == TileRetryAdvice.maximumTrackedKeys)
        #expect(advice.indexedCount == TileRetryAdvice.maximumTrackedKeys)
        #expect(
            advice.deadline(for: key, at: start) == start.advanced(by: .seconds(600)),
            "the latest refusal is the last to go"
        )
        #expect(advice.deadline(for: "osm/14/0/6357@2.0", at: start) == nil, "the soonest went instead")
    }

    /// A prune takes a few due keys out one by one, and builds the table again
    /// when they are most of it. Both have to leave the same table.
    @Test("a prune keeps exactly the deadlines still standing", arguments: [(10, 30), (100, 10)])
    func pruneKeepsWhatStillStands(dueCount: Int, standingCount: Int) {
        var advice = TileRetryAdvice()
        let due = (0..<dueCount).map { "due/\($0)" }
        let standing = (0..<standingCount).map { "standing/\($0)" }
        advice.record(standing[0], notBefore: start.advanced(by: .seconds(60)), at: start)
        for tile in due {
            advice.record(tile, notBefore: start.advanced(by: .seconds(60)), at: start)
        }
        for tile in standing {
            advice.record(tile, notBefore: start.advanced(by: .seconds(600)), at: start)
        }

        let later = start.advanced(by: .seconds(120))
        advice.record("fresh", notBefore: start.advanced(by: .seconds(700)), at: later)

        #expect(advice.count == standingCount + 1)
        #expect(advice.indexedCount == advice.count)
        #expect(due.allSatisfy { advice.deadline(for: $0, at: start) == nil })
        #expect(standing.allSatisfy { advice.deadline(for: $0, at: later) == start.advanced(by: .seconds(600)) })
        #expect(advice.deadline(for: "fresh", at: later) == start.advanced(by: .seconds(700)))
    }

    /// A tie goes by key, not by the order a hash seed lays the table out in.
    @Test("the soonest deadline is evicted first, and a tie goes by key")
    func evictionIsSoonestThenByKey() {
        var advice = TileRetryAdvice()
        for index in 0..<TileRetryAdvice.maximumTrackedKeys {
            advice.record("tile-\(1000 + index)", notBefore: start.advanced(by: .seconds(60)), at: start)
        }

        advice.record("tile-9999", notBefore: start.advanced(by: .seconds(60)), at: start)

        #expect(advice.count == TileRetryAdvice.maximumTrackedKeys)
        #expect(advice.deadline(for: "tile-1000", at: start) == nil)
        #expect(advice.deadline(for: "tile-1001", at: start) != nil)
        #expect(advice.deadline(for: "tile-9999", at: start) != nil)
    }

    // MARK: Feeding the backoff

    /// The failure count still escalates underneath, so the next failure is
    /// charged the next delay up.
    @Test("a longer server deadline pushes the retry out")
    func serverDeadlineOverridesAShorterBackoff() {
        var log = TileFailureLog(policy: TileRetryPolicy(delays: [.seconds(5), .seconds(15)]))
        let serverDeadline = start.advanced(by: .seconds(120))

        #expect(log.recordFailure(key, at: start, notBefore: serverDeadline) == serverDeadline)
        #expect(!log.mayAttempt(key, at: start.advanced(by: .seconds(119)), isOnline: true))
        #expect(log.mayAttempt(key, at: serverDeadline, isOnline: true))

        #expect(
            log.recordFailure(key, at: start) == start.advanced(by: .seconds(15)),
            "the escalation carried on underneath — this is the second failure, not the first"
        )
    }

    @Test("a shorter server deadline cannot bring a retry forward")
    func serverDeadlineCannotShortenABackoff() {
        var log = TileFailureLog(policy: TileRetryPolicy(delays: [.seconds(45)]))

        let retryAt = log.recordFailure(key, at: start, notBefore: start.advanced(by: .seconds(1)))
        #expect(retryAt == start.advanced(by: .seconds(45)))
        #expect(!log.mayAttempt(key, at: start.advanced(by: .seconds(2)), isOnline: true))
    }

    @Test("no advice leaves the policy untouched")
    func noAdviceLeavesThePolicyAlone() {
        var log = TileFailureLog(policy: TileRetryPolicy(delays: [.seconds(5)]))
        #expect(log.recordFailure(key, at: start, notBefore: nil) == start.advanced(by: .seconds(5)))
    }

    // MARK: End to end

    @Test("a rate-limited fetch leaves its deadline behind for the renderer")
    func rateLimitedFetchRecordsAdvice() async throws {
        let sandbox = TileSandbox(scripted: true)
        defer { sandbox.tearDown() }
        StubTileProtocol.alwaysRespond(
            with: .init(
                statusCode: RetryAfterHeader.tooManyRequests,
                data: Data("slow down".utf8),
                headers: [RetryAfterHeader.name: "120"]
            )
        )

        #expect(await sandbox.cache.loadTile(forKey: key, url: url()) == nil)

        let deadline = try #require(sandbox.cache.retryDeadline(for: url()))
        let waitSeconds = ContinuousClock.now.duration(to: deadline).components.seconds
        #expect(waitSeconds > 110 && waitSeconds <= 120)
    }

    @Test("a plain server error leaves no deadline")
    func plainErrorRecordsNothing() async {
        let sandbox = TileSandbox(scripted: true)
        defer { sandbox.tearDown() }
        StubTileProtocol.alwaysRespond(with: .status(500))

        #expect(await sandbox.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(sandbox.cache.retryDeadline(for: url()) == nil)
    }

    /// The renderer's failure log is keyed by tile path and the cache files
    /// advice under the URL it refused, so a wrong translation between them
    /// silently finds nothing.
    @Test("the overlay finds the advice its renderer will ask for")
    func overlayTranslatesThePathToTheAdvisedKey() async {
        let sandbox = TileSandbox(scripted: true)
        defer { sandbox.tearDown() }
        StubTileProtocol.alwaysRespond(
            with: .init(
                statusCode: RetryAfterHeader.serviceUnavailable,
                data: Data(),
                headers: [RetryAfterHeader.name: "60"]
            )
        )
        let overlay = TileOverlay(
            providerID: "osm",
            urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
            cache: sandbox.cache,
            autoSaveStore: sandbox.store
        )
        let path = MKTileOverlayPath(x: 9500, y: 14_600, z: 15, contentScaleFactor: 2)

        #expect(overlay.retryDeadline(at: path) == nil, "precondition: nothing has failed yet")
        let disposition = await offMainAsync { await overlay.cacheTile(at: path) }
        #expect(disposition == .failed, "precondition: a 503 is a failed load")
        #expect(overlay.retryDeadline(at: path) != nil)
    }

    /// Written out rather than borrowed from the parser, so that a test fails
    /// if the parser's own formatter is wrong.
    private static func imfFixdate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }
}

/// `offMain` for work that is already `async`: `TileOverlay.cacheTile(at:)`
/// inherits its caller's isolation.
@concurrent
private func offMainAsync<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
    await work()
}
