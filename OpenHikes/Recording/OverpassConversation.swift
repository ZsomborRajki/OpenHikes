//
//  OverpassConversation.swift
//  OpenHikes
//
//  One request to Overpass, for the Community and place searches:
//
//  - after a `429`, nothing is sent until the time it named has passed. The
//    launch shares one deadline: ``OverpassRetryDeadline``;
//  - a refusal that came back quickly is asked again once, because a slot is
//    usually free by then. One that took the whole budget is not.
//
//  Decoding is inside the retry, because a busy server can also answer 200:
//  see ``OverpassRequest/abort(_:)``. ``OverpassTrailGraphProvider`` does not
//  use this: it skips a refused region instead of asking again.

import Foundation
import os

/// The rate-limit gate and the one busy retry, in front of one Overpass
/// endpoint. Nothing here makes one request wait for another.
nonisolated struct OverpassConversation: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> OverpassHTTPResponse

    private static let logger = Logger(subsystem: "OpenHikes", category: "Overpass")

    /// How long a busy answer may have taken and still be worth asking again,
    /// in seconds. Above a dispatcher's refusal, measured at 8 and 9 seconds,
    /// and well below the whole budget of a query that ran and was abandoned.
    private static let busyRetryCeiling: TimeInterval = 20

    private let endpoint: URL
    private let transport: Transport
    private let clock: @Sendable () -> Date
    /// How this waits between a busy answer and asking once more, a seam as
    /// ``clock`` is.
    private let pause: @Sendable (TimeInterval) async throws -> Void
    /// What this conversation is about, for the log line a rate limit writes.
    private let subject: String

    /// When Overpass will accept another request, shared with every other
    /// caller the launch hands it.
    private let retryDeadline: OverpassRetryDeadline

    init(
        subject: String,
        endpoint: URL = OverpassRequest.defaultEndpoint,
        clock: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        },
        retryDeadline: OverpassRetryDeadline = OverpassRetryDeadline(),
        transport: Transport? = nil
    ) {
        self.subject = subject
        self.retryDeadline = retryDeadline
        self.endpoint = endpoint
        self.clock = clock
        self.pause = pause
        self.transport = transport ?? OverpassRequest.liveTransport()
    }

    /// Throws while a `429`'s `Retry-After` is still running. Callable on its
    /// own, for a caller with a loop to get out of.
    func checkRateLimit() throws {
        guard let delay = retryDeadline.delay(at: clock()) else { return }
        throw TrailGraphProviderError.rateLimited(retryAfter: delay)
    }

    /// Runs one pass: the gate, the request, the caller's own decode, and one
    /// more attempt when the server answered *not this second*.
    ///
    /// `@concurrent` because `decoding` parses a whole answer, which would
    /// otherwise run on the actor of whoever asked.
    ///
    /// - Parameters:
    ///   - serverTimeout: The `[timeout:]` this query carries: see
    ///     ``OverpassRequest/idleTimeout(forServerTimeout:)``.
    ///   - decoding: What turns the body into an answer, or a `200` carrying a
    ///     `remark` into the failure it is.
    @concurrent
    func fetch<T: Sendable>(
        _ query: String,
        awaiting serverTimeout: Int,
        decoding: @Sendable (Data) throws -> T
    ) async throws -> T {
        try checkRateLimit()
        return try await retryingWhenBusy {
            try decoding(try await send(query, awaiting: serverTimeout))
        }
    }

    /// Runs `work`, and once more when the server refused it quickly: see
    /// ``busyRetryCeiling``.
    ///
    /// A `429` is never retried. The gate is checked again after the pause,
    /// because a parallel request can have earned one meanwhile.
    private func retryingWhenBusy<T>(_ work: () async throws -> T) async throws -> T {
        let startedAt = clock()
        do {
            return try await work()
        } catch {
            guard OverpassRequest.isMomentarilyBusy(error),
                  clock().timeIntervalSince(startedAt) < Self.busyRetryCeiling
            else { throw error }
            let waited = Int(clock().timeIntervalSince(startedAt))
            Self.logger.notice(
                "Overpass was busy after \(waited, privacy: .public)s; asking once more."
            )
            try await pause(OverpassRequest.busyRetryDelay)
            try Task.checkCancellation()
            try checkRateLimit()
            return try await work()
        }
    }

    /// One request, and the reading of a `429` into the gate above.
    private func send(_ query: String, awaiting serverTimeout: Int) async throws -> Data {
        try Task.checkCancellation()
        let response = try await transport(
            OverpassRequest.post(query, to: endpoint, awaiting: serverTimeout)
        )
        do {
            return try OverpassRequest.body(of: response)
        } catch let error as TrailGraphProviderError {
            if case .rateLimited(let delay) = error {
                // The later of two deadlines holds, so it is also the one
                // reported.
                let held = retryDeadline.refuse(for: delay, at: clock())
                Self.logger.error(
                    """
                    Overpass rate-limited \(subject, privacy: .public) \
                    for \(delay, privacy: .public)s.
                    """
                )
                throw TrailGraphProviderError.rateLimited(retryAfter: held)
            }
            throw error
        }
    }
}
