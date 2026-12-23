//
//  OverpassConversationTests.swift
//  OpenHikesTests
//
//  What ``OverpassConversation`` owes a caller whichever feature it is: the
//  decode off the caller's actor, and a gate read again after a wait.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@Suite("One conversation with Overpass")
struct OverpassConversationTests {
    private static let httpOK = 200
    private static let httpGatewayTimeout = 504

    private static func conversation(
        answering statusCode: Int,
        requests: Counter,
        deadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in /* nothing waits in a suite */ }
    ) -> OverpassConversation {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return OverpassConversation(
            subject: "a suite",
            clock: { now },
            pause: pause,
            retryDeadline: deadline,
            transport: { _ in
                requests.increment()
                return OverpassHTTPResponse(data: Data(), statusCode: statusCode, headers: [:])
            }
        )
    }

    @Test("an answer is decoded off the main actor, though the main actor asked")
    func decodesOffTheMainActor() async throws {
        let requests = Counter()
        let conversation = Self.conversation(answering: Self.httpOK, requests: requests)

        let decodedOnMain = try await conversation.fetch("query", awaiting: 10) { _ in Thread.isMainThread }

        #expect(!decodedOnMain)
        #expect(requests.count == 1)
    }

    /// Another caller's `429` can land while this one waits to ask a busy
    /// server again, and the second attempt has to be refused by it.
    @Test("a 429 another caller earns during the wait stops the second attempt")
    func aRefusalDuringTheWaitStopsTheRetry() async throws {
        let requests = Counter()
        let deadline = OverpassRetryDeadline()
        let conversation = Self.conversation(
            answering: Self.httpGatewayTimeout,
            requests: requests,
            deadline: deadline,
            pause: { _ in deadline.refuse(for: 120, at: Date(timeIntervalSince1970: 1_800_000_000)) }
        )

        let error = await #expect(throws: TrailGraphProviderError.self) {
            _ = try await conversation.fetch("query", awaiting: 10) { $0 }
        }

        #expect(CuratedTrailOutage(try #require(error)) == .rateLimited(retryAfter: 120))
        #expect(requests.count == 1)
    }
}

nonisolated private final class Counter: Sendable {
    private let value = Mutex(0)

    var count: Int { value.withLock { $0 } }

    func increment() {
        value.withLock { $0 += 1 }
    }
}
