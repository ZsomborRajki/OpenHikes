//
//  OverpassRequestTests.swift
//  OpenHikesTests
//
//  The rules every Overpass caller shares. A feature test would not notice one
//  that is wrong, because the feature still works against a server that is not
//  busy.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Overpass request")
struct OverpassRequestTests {
    private static let endpoint = URL(string: "https://overpass.invalid/api/interpreter")!

    /// ``OverpassRequest/idleTimeout(forServerTimeout:)`` says why: a request
    /// cancelled while the server is still working loses the answer that was
    /// coming.
    @Test("the client outwaits the queue and the query together")
    func theClientOutwaitsTheServer() {
        for serverTimeout in [
            CuratedTrailQuery.listingTimeoutSeconds,
            CuratedTrailQuery.geometryTimeoutSeconds,
            OverpassTrailGraphProvider.queryTimeoutSeconds,
        ] {
            let patience = OverpassRequest.idleTimeout(forServerTimeout: serverTimeout)

            #expect(
                patience > TimeInterval(serverTimeout) + OverpassRequest.queueAllowance,
                "a query asking for \(serverTimeout)s can be queued for 15s before it starts"
            )
        }
    }

    @Test("a request's patience is derived from the query it carries")
    func patienceFollowsTheQuery() {
        let brief = OverpassRequest.post("[out:json][timeout:5];", to: Self.endpoint, awaiting: 5)
        let long = OverpassRequest.post("[out:json][timeout:90];", to: Self.endpoint, awaiting: 90)

        #expect(long.timeoutInterval - brief.timeoutInterval == 85)
    }

    /// A gateway refusing in front of Overpass, and a query the server gave up
    /// on. The next request may well be admitted.
    @Test("a gateway refusal and an abandoned query are momentary")
    func busyIsAGatewayOrAnAbort() {
        for statusCode in [502, 503, 504] {
            #expect(
                OverpassRequest.isMomentarilyBusy(
                    TrailGraphProviderError.server(statusCode: statusCode)
                )
            )
        }
        #expect(
            OverpassRequest.isMomentarilyBusy(
                TrailGraphProviderError.aborted("runtime error: Query timed out")
            )
        )
    }

    /// It names the seconds it wants to be left alone, and asking again inside
    /// them can turn one rate limit into a block, for everyone at that address.
    @Test("a rate limit is not a momentary condition")
    func aRateLimitIsNotMomentary() {
        #expect(!OverpassRequest.isMomentarilyBusy(
            TrailGraphProviderError.rateLimited(retryAfter: 60)
        ))
    }

    /// None of these gets a better answer by being asked twice.
    @Test("everything else is answered once")
    func nothingElseIsRetried() {
        let errors: [any Error] = [
            TrailGraphProviderError.server(statusCode: 404),
            TrailGraphProviderError.invalidResponse,
            TrailGraphProviderError.malformedGraph("not JSON"),
            URLError(.notConnectedToInternet),
        ]

        for error in errors {
            #expect(!OverpassRequest.isMomentarilyBusy(error))
        }
    }

    /// The `200` that is not an answer (``OverpassRequest/abort(_:)``). An
    /// absent or blank remark is nothing to report.
    @Test("a remark is a failure and nothing else is")
    func onlyARemarkIsAnAbort() {
        #expect(OverpassRequest.abort(nil) == nil)
        #expect(OverpassRequest.abort("") == nil)
        #expect(OverpassRequest.abort("   \n ") == nil)
        #expect(
            OverpassRequest.abort("runtime error: Query timed out")
                == .aborted("runtime error: Query timed out")
        )
    }

    @Test("every request identifies this app")
    func everyRequestIdentifiesItself() {
        let request = OverpassRequest.post("[out:json];", to: Self.endpoint, awaiting: 25)

        #expect(request.value(forHTTPHeaderField: "User-Agent") == TileCache.userAgent)
        #expect(request.httpMethod == "POST")
    }

    /// `inf` and `1e400` parse as `TimeInterval`s and trap in the caption, and a
    /// day would silence Overpass until relaunch.
    @Test("a 429's Retry-After is read the way the tile path reads it")
    func retryAfterIsBounded() throws {
        func delay(_ header: String) throws -> TimeInterval {
            let response = OverpassHTTPResponse(
                data: Data(), statusCode: 429, headers: ["retry-after": header]
            )
            do {
                _ = try OverpassRequest.body(of: response)
            } catch TrailGraphProviderError.rateLimited(let retryAfter) {
                return retryAfter
            }
            throw TrailGraphProviderError.invalidResponse
        }
        let fallback = OverpassRequest.defaultRetryDelay
        let ceiling = TimeInterval(RetryAfterHeader.maximumDelay.components.seconds)

        #expect(try delay("90") == 90)
        #expect(try delay("inf") == fallback)
        #expect(try delay("1e400") == fallback)
        #expect(try delay("-5") == fallback)
        #expect(try delay("86400") == ceiling)
    }
}
