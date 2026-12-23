//
//  CuratedTrailSourceTests+Busy.swift
//  OpenHikesTests
//
//  When a busy Overpass is asked again, and only once.
//
//  With no slot free it refuses within seconds (8, measured against
//  `overpass-api.de` on 2026-09-17), and the next request is often admitted. A
//  refusal that took the whole budget would spend it again for the same answer.
//  A `429` names how long to leave it alone, and asking sooner can get an
//  address blocked that a whole network shares.
//
//  The clock and the pause are injected, so nothing here waits.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

extension CuratedTrailSourceTests {
    /// What the source asked to wait for.
    private final class PauseLog: Sendable {
        // `nonisolated`, because the seam is called on no actor.
        private let waits = Mutex<[TimeInterval]>([])

        nonisolated var recorded: [TimeInterval] { waits.withLock { $0 } }

        nonisolated private func record(_ seconds: TimeInterval) {
            waits.withLock { $0.append(seconds) }
        }

        nonisolated var pause: @Sendable (TimeInterval) async throws -> Void {
            { [self] seconds in record(seconds) }
        }
    }

    /// What a gateway in front of a busy Overpass answers with, measured.
    private static let httpGatewayTimeout = 504
    private static let httpTooManyRequests = 429

    private static func gatewayRefusal() -> OverpassHTTPResponse {
        OverpassHTTPResponse(data: Data(), statusCode: httpGatewayTimeout, headers: [:])
    }

    @Test("a gateway refusal that arrives quickly is asked once more")
    func aQuickRefusalIsRetried() async throws {
        let pauses = PauseLog()
        let (source, stub) = Self.makeSource(
            [
                Self.gatewayRefusal(),
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
            ],
            pause: pauses.pause
        )

        let trails = try await Self.search(source)

        #expect(trails.map(\.name) == ["Near Loop", "Far Path"], "the second ask answered")
        #expect(await stub.requestCount == 3, "the refused listing pass, again, then the geometry")
        #expect(pauses.recorded == [OverpassRequest.busyRetryDelay], "waited once, briefly")
    }

    @Test("a second refusal is the answer")
    func aSecondRefusalIsTheAnswer() async throws {
        let pauses = PauseLog()
        let (source, stub) = Self.makeSource(
            [Self.gatewayRefusal(), Self.gatewayRefusal()],
            pause: pauses.pause
        )

        let error = await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }

        #expect(await stub.requestCount == 2, "asked twice, and only twice")
        #expect(pauses.recorded.count == 1)
        #expect(
            CuratedTrailOutage(try #require(error)) == .busy,
            "and it reaches the hiker as busy rather than as unreachable"
        )
    }

    @Test("a refusal that took the whole budget is not asked again")
    func aSlowRefusalIsNotRetried() async throws {
        let pauses = PauseLog()
        let clock = TestClock()
        let (source, stub) = Self.makeSource(
            [
                Self.gatewayRefusal(),
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
            ],
            clock: clock,
            onRequest: { clock.advance(by: 25) },
            pause: pauses.pause
        )

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }

        #expect(await stub.requestCount == 1, "the slow refusal stands")
        #expect(pauses.recorded.isEmpty, "and nothing waited to ask again")
    }

    @Test("a rate limit is not asked again")
    func aRateLimitIsNotRetried() async throws {
        let pauses = PauseLog()
        let (source, stub) = Self.makeSource(
            [
                OverpassHTTPResponse(
                    data: Data(),
                    statusCode: Self.httpTooManyRequests,
                    headers: ["retry-after": "120"]
                ),
                Self.ok(Self.listingBody),
            ],
            pause: pauses.pause
        )

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }

        #expect(await stub.requestCount == 1)
        #expect(pauses.recorded.isEmpty)
    }

    /// Never an HTTP error: a query the server abandoned answers `200` with a
    /// `remark`. So the retry has to be around the decode
    /// (`OverpassConversation.retryingWhenBusy(_:)`).
    @Test("an abandoned query is asked once more too")
    func anAbandonedQueryIsRetried() async throws {
        let pauses = PauseLog()
        let (source, stub) = Self.makeSource(
            [
                Self.ok(#"{"elements":[],"remark":"runtime error: Query timed out"}"#),
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
            ],
            pause: pauses.pause
        )

        let trails = try await Self.search(source)

        #expect(!trails.isEmpty)
        #expect(await stub.requestCount == 3)
        #expect(pauses.recorded == [OverpassRequest.busyRetryDelay])
    }
}
