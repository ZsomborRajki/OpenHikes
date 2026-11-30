//
//  OverpassSharedDeadlineTests.swift
//  OpenHikesTests
//
//  One `429`, one address: a refusal the Community search earns stops the
//  place search, and the reverse, because the launch hands both the same
//  ``OverpassRetryDeadline``. Each source keeps its own transport stub, so a
//  request the second one made is one this file can count.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Overpass's deadline, shared across searches")
struct OverpassSharedDeadlineTests {
    private static let httpTooManyRequests = 429
    private static let endpoint = URL(string: "https://overpass.invalid/api/interpreter")!
    private static let area = CommunitySearchArea(
        coordinate: CLLocationCoordinate2D(latitude: 47.62, longitude: 12.97),
        radiusMeters: 8000
    )

    private static func refused(for seconds: Int) -> OverpassHTTPResponse {
        OverpassHTTPResponse(
            data: Data(),
            statusCode: httpTooManyRequests,
            headers: ["retry-after": "\(seconds)"]
        )
    }

    private static func curated(
        _ responses: [OverpassHTTPResponse],
        clock: TestClock,
        deadline: OverpassRetryDeadline
    ) -> (CuratedTrailSource, CuratedTransportStub) {
        let stub = CuratedTransportStub(responses: responses)
        let source = CuratedTrailSource(
            endpoint: endpoint,
            directory: nil,
            clock: clock.read,
            pause: { _ in /* nothing waits in a suite */ },
            retryDeadline: deadline,
            transport: { await stub.answer($0) }
        )
        return (source, stub)
    }

    private static func places(
        _ responses: [OverpassHTTPResponse],
        clock: TestClock,
        deadline: OverpassRetryDeadline
    ) -> (TrailPointSource, CuratedTransportStub) {
        let stub = CuratedTransportStub(responses: responses)
        let source = TrailPointSource(
            endpoint: endpoint,
            clock: clock.read,
            pause: { _ in /* nothing waits in a suite */ },
            directory: nil,
            retryDeadline: deadline,
            transport: { await stub.answer($0) }
        )
        return (source, stub)
    }

    @Test("a Community search's 429 stops the place search without a request")
    func curatedRefusalStopsPlaces() async throws {
        let clock = TestClock()
        let deadline = OverpassRetryDeadline()
        let (curated, curatedStub) = Self.curated([Self.refused(for: 30)], clock: clock, deadline: deadline)
        let (places, placesStub) = Self.places([], clock: clock, deadline: deadline)

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await curated.listings(near: Self.area, limit: 25)
        }
        #expect(await curatedStub.requestCount == 1)

        clock.advance(by: 10)
        let error = await #expect(throws: TrailGraphProviderError.self) {
            _ = try await places.places(near: Self.area)
        }
        #expect(await placesStub.requestCount == 0, "the refusal holds for every caller")
        #expect(CuratedTrailOutage(try #require(error)) == .rateLimited(retryAfter: 20))
    }

    @Test("a place search's 429 stops the Community search until the clock passes it")
    func placesRefusalStopsCurated() async throws {
        let clock = TestClock()
        let deadline = OverpassRetryDeadline()
        let (places, placesStub) = Self.places([Self.refused(for: 30)], clock: clock, deadline: deadline)
        let (curated, curatedStub) = Self.curated([], clock: clock, deadline: deadline)

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await places.places(near: Self.area)
        }
        #expect(await placesStub.requestCount == 1)

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await curated.listings(near: Self.area, limit: 25)
        }
        #expect(await curatedStub.requestCount == 0)

        // Past the deadline the Community search asks again. The stub's dry
        // queue answers an empty body, which is not a rate limit.
        clock.advance(by: 31)
        _ = try? await curated.listings(near: Self.area, limit: 25)
        #expect(await curatedStub.requestCount == 1)
    }

    /// Two searches in flight when the first `429` lands: the place search
    /// is told to wait two minutes while the Community search is still on
    /// the wire, then the Community search is told ten seconds. The gate
    /// holds the two minutes, so ten seconds is the wrong thing to tell a
    /// hiker, who would ask again and be refused without a request.
    @Test("a 429 under a longer deadline reports the longer wait")
    func refusalReportsTheDeadlineThatHolds() async throws {
        let clock = TestClock()
        let deadline = OverpassRetryDeadline()
        let stub = CuratedTransportStub(
            responses: [Self.refused(for: 10)],
            onRequest: { deadline.refuse(for: 120, at: clock.now) }
        )
        let curated = CuratedTrailSource(
            endpoint: Self.endpoint,
            directory: nil,
            clock: clock.read,
            pause: { _ in /* nothing waits in a suite */ },
            retryDeadline: deadline,
            transport: { await stub.answer($0) }
        )

        let error = await #expect(throws: TrailGraphProviderError.self) {
            _ = try await curated.listings(near: Self.area, limit: 25)
        }

        #expect(await stub.requestCount == 1)
        #expect(CuratedTrailOutage(try #require(error)) == .rateLimited(retryAfter: 120))
    }
}
