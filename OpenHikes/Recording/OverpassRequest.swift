//
//  OverpassRequest.swift
//  OpenHikes
//
//  How this app asks Overpass anything, in one place: the `User-Agent` that
//  identifies it, the form encoding, how long to wait, and the reading of a
//  refusal. A second copy that forgot the `User-Agent` would fail no test, and
//  make this app anonymous traffic against a volunteer-run service that asks
//  not to have any.

import Foundation

nonisolated enum OverpassRequest {
    /// The public Overpass instance every caller asks by default.
    static let defaultEndpoint = URL(string: "https://overpass-api.de/api/interpreter")!

    /// How long to wait after a `429` that names no `Retry-After`, in seconds.
    static let defaultRetryDelay: TimeInterval = 60

    /// The longest Overpass keeps a request queued before a slot frees, in
    /// seconds, by its own documentation. It sends nothing meanwhile.
    static let queueAllowance: TimeInterval = 15

    /// What the answer itself may take once the query is done, in seconds: up
    /// to 1.4 MB for a geometry page
    /// (``CuratedTrailQuery/geometryBatchLimit``), on one bar of signal.
    static let transferAllowance: TimeInterval = 20

    /// How long to leave a request that has gone quiet, for a query that asked
    /// the server for `serverTimeout` seconds.
    ///
    /// `URLRequest.timeoutInterval` is an idle timeout, and Overpass sends
    /// nothing until the query is finished. So it has to cover the queue and
    /// the whole execution, or the socket is cancelled while an answer is
    /// coming. The transfer allowance is also slack for a server that overruns
    /// its own limit: a `[timeout:2]` query was once aborted after 39 seconds.
    static func idleTimeout(forServerTimeout serverTimeout: Int) -> TimeInterval {
        queueAllowance + TimeInterval(serverTimeout) + transferAllowance
    }

    /// How long to leave a server that answered *busy* before asking again.
    /// Short, because a dispatcher's refusal means only that every slot was
    /// taken at that instant.
    static let busyRetryDelay: TimeInterval = 2

    /// Whether `error` is Overpass saying *not this second*. A `429` is not:
    /// it asks to be left alone for a named time, and asking inside it is what
    /// turns a rate limit into a block.
    static func isMomentarilyBusy(_ error: any Error) -> Bool {
        guard let overpass = error as? TrailGraphProviderError else { return false }
        switch overpass {
        case .aborted:
            return true
        case .server(let statusCode):
            return busyStatusCodes.contains(statusCode)
        case .invalidResponse, .malformedGraph, .rateLimited:
            return false
        }
    }

    /// What a gateway in front of a busy Overpass answers with. `504` is the
    /// one measured.
    static let busyStatusCodes: Set<Int> = [badGatewayCode, serviceUnavailableCode, gatewayTimeoutCode]

    private static let successRange = 200..<300
    private static let rateLimitCode = 429
    private static let badGatewayCode = 502
    private static let serviceUnavailableCode = 503
    private static let gatewayTimeoutCode = 504

    /// A POST of `query` to `endpoint`.
    ///
    /// The body goes through `URLComponents.percentEncodedQuery`, because `;`,
    /// `=`, `&` and `+` all appear in ordinary filters, and one left unescaped
    /// truncates the query into something that still parses.
    ///
    /// - Parameter serverTimeout: The `[timeout:]` the query itself carries:
    ///   see ``idleTimeout(forServerTimeout:)``.
    static func post(
        _ query: String,
        to endpoint: URL,
        awaiting serverTimeout: Int
    ) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = idleTimeout(forServerTimeout: serverTimeout)
        request.setValue(
            "application/x-www-form-urlencoded; charset=utf-8",
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The one header a volunteer-run API asks for by name.
        request.setValue(TileCache.userAgent, forHTTPHeaderField: "User-Agent")
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "data", value: query)]
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        return request
    }

    /// The body of a successful response, or the typed failure it was.
    static func body(of response: OverpassHTTPResponse) throws -> Data {
        switch response.statusCode {
        case successRange:
            return response.data
        case rateLimitCode:
            // Bounded, so that `inf` and `1e30` are no advice and a day is
            // fifteen minutes. It takes the HTTP-date form too.
            let delay = response.headers["retry-after"]
                .flatMap { RetryAfterHeader.delay(from: $0) }
                .map { TimeInterval($0.components.seconds) } ?? defaultRetryDelay
            throw TrailGraphProviderError.rateLimited(retryAfter: delay)
        default:
            throw TrailGraphProviderError.server(statusCode: response.statusCode)
        }
    }

    /// The failure a `200` is carrying, if it is carrying one.
    ///
    /// **A query the server gave up on answers with HTTP 200 and well-formed
    /// JSON**: an empty or partial `elements`, and a `remark` such as "runtime
    /// error: Query timed out". Read blind, that is *there is nothing here*: a
    /// tile cached as trailless, or a caption telling a hiker there are no
    /// trails where they stand.
    ///
    /// Read instead of the rows and never beside them, because a partial
    /// answer is a biased slice of the area. Running out of memory and a
    /// dispatcher too busy to start arrive the same way.
    static func abort(_ remark: String?) -> TrailGraphProviderError? {
        guard let remark, !remark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return .aborted(remark)
    }

    /// `data` read as an Overpass answer, or the error that says it is not
    /// one: an overloaded Overpass answers with an HTML page carrying HTTP
    /// 200, and one that gave up with a remark (``abort(_:)``). Every decoder
    /// of an Overpass body starts here, so that none can forget either.
    static func decode<Answer: OverpassAnswer>(
        _: Answer.Type,
        from data: Data
    ) throws -> Answer {
        let answer: Answer
        do {
            answer = try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw TrailGraphProviderError.malformedGraph(error.localizedDescription)
        }
        if let abort = abort(answer.remark) { throw abort }
        return answer
    }

    /// The live transport every caller uses unless a suite hands it one of its
    /// own (*Deliberate test seams* in AGENTS.md). A proxy can answer
    /// something that is no `HTTPURLResponse`, which a force-cast would trap
    /// on.
    static func liveTransport() -> @Sendable (URLRequest) async throws -> OverpassHTTPResponse {
        { request in
            let (data, urlResponse) = try await URLSession.shared.data(for: request)
            guard let httpResponse = urlResponse as? HTTPURLResponse else {
                throw TrailGraphProviderError.invalidResponse
            }
            return OverpassHTTPResponse(
                data: data,
                statusCode: httpResponse.statusCode,
                headers: headers(of: httpResponse)
            )
        }
    }

    /// Lowercased header names, the way ``body(of:)`` looks one up. Mirrors
    /// vary in the case they send, and a missed `Retry-After` turns a rate
    /// limit into a sixty-second guess.
    static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            headers[String(describing: key).lowercased()] = String(describing: value)
        }
        return headers
    }
}

/// A body Overpass answered with, whose `remark`
/// ``OverpassRequest/decode(_:from:)`` always reads.
nonisolated protocol OverpassAnswer: Decodable {
    var remark: String? { get }
}
