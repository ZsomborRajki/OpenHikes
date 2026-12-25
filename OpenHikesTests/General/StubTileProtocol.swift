//
//  StubTileProtocol.swift
//  OpenHikesTests
//
//  A `URLProtocol` that answers every tile request from a script the test
//  writes, and records what was asked for.
//
//  A `URLProtocol` rather than a closure swapped in for `URLSession.data`,
//  because half of what's worth testing here is what URLSession itself
//  produces: the User-Agent OSM's usage policy requires, the request that
//  a cache hit is supposed to *not* make, and the single request two loads of
//  one tile share. A stub further up would take all of that on trust.
//
//  The script is the whole process's, so two tests at once would answer each
//  other's requests. `OpenHikes.xctestplan` runs one at a time.
//

import Foundation
@testable import OpenHikes
import Synchronization

/// `@unchecked` because of the superclass: `URLProtocol` is not declared
/// `Sendable` by the SDK. The one piece of shared state is a `Mutex`.
nonisolated final class StubTileProtocol: URLProtocol, @unchecked Sendable {
    /// What the tile server says back.
    struct Response: Sendable {
        var statusCode: Int = 200
        var data = Data()
        var headers: [String: String] = [:]
        /// Answer with a `URLResponse` that isn't an `HTTPURLResponse` — the
        /// case `fetchTile` refuses before it looks at any status code.
        var isHTTP: Bool = true
        /// Fail at the transport layer instead of answering at all.
        var failure: URLError?

        /// A real, decodable PNG — what a tile server actually sends.
        static func tile(statusCode: Int = 200, headers: [String: String] = [:]) -> Self {
            Self(statusCode: statusCode, data: TileStore.tileData, headers: headers)
        }

        /// A 200 carrying something that isn't an image: a captive-portal
        /// login page, an HTML error body, a truncated download.
        static func undecodable(_ body: String = "<html>Rate limited</html>") -> Self {
            let httpOK = 200
            return Self(statusCode: httpOK, data: Data(body.utf8))
        }

        static func status(_ code: Int) -> Self {
            Self(statusCode: code, data: Data("error".utf8))
        }
    }

    private struct State {
        var responder: (@Sendable (URL) -> Response)?
        var requests: [URLRequest] = []
        /// Continuations waiting for the request count to reach a threshold.
        var requestWaiters: [(threshold: Int, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private static let state = Mutex(State())
    /// Where a response waits between ``holdResponses()`` and
    /// ``releaseResponses()``.
    private static let gate = TestGate(isOpen: true)

    /// A session configuration that routes every request here.
    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubTileProtocol.self]
        return configuration
    }

    static func reset() {
        let staleWaiters = state.withLock { s in
            defer { s = State() }
            return s.requestWaiters.map(\.continuation)
        }
        // Resume any leftover waiters so they don't leak after a tearDown.
        for continuation in staleWaiters { continuation.resume() }
        gate.open()
    }

    /// Parks every response until ``releaseResponses()``, so that what a test
    /// does in between comes before the response on a busy machine too.
    static func holdResponses() { gate.close() }

    static func releaseResponses() { gate.open() }

    /// Answers every request the same way.
    static func alwaysRespond(with response: Response) {
        state.withLock { $0.responder = { _ in response } }
    }

    /// Answers each request by its URL, for a test whose tiles come from two
    /// servers: a vector tile server and the raster server behind it.
    static func respond(_ responder: @escaping @Sendable (URL) -> Response) {
        state.withLock { $0.responder = responder }
    }

    static var requests: [URLRequest] { state.withLock { $0.requests } }
    static var requestCount: Int { state.withLock { $0.requests.count } }

    /// Suspends until at least `count` requests have been received by the stub.
    ///
    /// Use this instead of a `Task.yield()` spin loop when a test needs to
    /// know that a fetch is genuinely in flight before taking an action. The
    /// continuation is resumed inside the `Mutex` lock, so there is no window
    /// between "count reached" and "waiter woken".
    static func waitForRequest(count: Int = 1) async {
        await withCheckedContinuation { continuation in
            let alreadyMet = state.withLock { s -> Bool in
                if s.requests.count >= count { return true }
                s.requestWaiters.append((threshold: count, continuation: continuation))
                return false
            }
            if alreadyMet { continuation.resume() }
        }
    }

    // MARK: URLProtocol

    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = request
        let response = Self.state.withLock { state in
            state.requests.append(request)
            let count = state.requests.count
            state.requestWaiters.removeAll { waiter in
                guard waiter.threshold <= count else { return false }
                waiter.continuation.resume()
                return true
            }
            return state.responder.map { $0(request.url ?? URL(string: "https://example.invalid")!) }
        }

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        // No script for this URL is a test bug, not a server behaviour —
        // surface it as a distinctive failure rather than a silent empty body.
        guard let response else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        Task {
            await Self.gate.wait()
            self.deliver(response, for: url)
        }
    }

    override func stopLoading() { /* no-op: responses are delivered asynchronously */ }

    private func deliver(_ response: Response, for url: URL) {
        if let failure = response.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }

        let urlResponse: URLResponse
        if response.isHTTP {
            guard let http = HTTPURLResponse(
                url: url,
                statusCode: response.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: response.headers
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            urlResponse = http
        } else {
            urlResponse = URLResponse(
                url: url,
                mimeType: "image/png",
                expectedContentLength: response.data.count,
                textEncodingName: nil
            )
        }

        client?.urlProtocol(self, didReceive: urlResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
