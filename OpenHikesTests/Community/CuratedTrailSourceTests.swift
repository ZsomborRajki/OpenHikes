//
//  CuratedTrailSourceTests.swift
//  OpenHikesTests
//
//  The transport and the clock are injected, because a back-off can be watched
//  only against a clock the test holds.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

/// Records every request and answers each with the next queued response.
actor CuratedTransportStub {
    /// A queue that has run dry answers with a success and no body, so that an
    /// unexpected request fails on that body and not on a status code.
    private static let httpOK = 200

    private(set) var bodies: [String] = []
    private var responses: [OverpassHTTPResponse]
    /// Run as each request is answered, for a case that moves the clock while
    /// one is in flight.
    private let onRequest: (@Sendable () -> Void)?

    init(responses: [OverpassHTTPResponse], onRequest: (@Sendable () -> Void)? = nil) {
        self.responses = responses
        self.onRequest = onRequest
    }

    var requestCount: Int { bodies.count }

    func answer(_ request: URLRequest) -> OverpassHTTPResponse {
        onRequest?()
        bodies.append(Self.query(of: request))
        guard !responses.isEmpty else {
            return OverpassHTTPResponse(data: Data(), statusCode: Self.httpOK, headers: [:])
        }
        return responses.removeFirst()
    }

    /// The Overpass query out of a form-encoded body.
    private static func query(of request: URLRequest) -> String {
        guard let body = request.httpBody,
              let encoded = String(data: body, encoding: .utf8)
        else { return "" }
        var components = URLComponents()
        components.percentEncodedQuery = encoded
        return components.queryItems?.first { $0.name == "data" }?.value ?? ""
    }
}

@Suite("Curated trail source")
struct CuratedTrailSourceTests {
    // MARK: - Fixtures

    /// Both day hikes, each a single two-point way.
    static let geometryBody = """
    {"elements":[
        {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking","roundtrip":"yes"},
        "bounds":{"minlat":47.620,"minlon":12.970,"maxlat":47.628,"maxlon":12.980},
        "members":[{"type":"way","role":"","geometry":[
            {"lat":47.620,"lon":12.970},{"lat":47.628,"lon":12.980}]}]},
        {"type":"relation","id":22,"tags":{"name":"Far Path","route":"hiking"},
        "bounds":{"minlat":47.700,"minlon":13.050,"maxlat":47.708,"maxlon":13.060},
        "members":[{"type":"way","role":"","geometry":[
            {"lat":47.700,"lon":13.050},{"lat":47.708,"lon":13.060}]}]}
    ]}
    """

    /// Also the status of the HTML page Overpass serves when it is too busy.
    private static let httpOK = 200
    static let httpRateLimited = 429

    /// Clear of the ids the listing body carries.
    private static let crowdFirstID: Int64 = 1000

    /// How many routes ``CuratedTrailSource`` keeps. Spelled again here,
    /// because an eviction test that followed the constant would pass whatever
    /// it became.
    private static let cacheCapacity = 100

    /// `count` day hikes in one `out geom` answer, for overrunning the cache.
    private static func crowd(of count: Int) -> String {
        let elements = (0..<count).map { index -> String in
            let latitude = 47.0 + Double(index) / 10_000
            return """
            {"type":"relation","id":\(crowdFirstID + Int64(index)),
            "tags":{"name":"Crowd \(index)","route":"hiking"},
            "bounds":{"minlat":\(latitude),"minlon":12.0,
            "maxlat":\(latitude + 0.008),"maxlon":12.01},
            "members":[{"type":"way","role":"","geometry":[
            {"lat":\(latitude),"lon":12.0},{"lat":\(latitude + 0.008),"lon":12.01}]}]}
            """
        }
        return "{\"elements\":[\(elements.joined(separator: ","))]}"
    }

    static func ok(_ json: String) -> OverpassHTTPResponse {
        OverpassHTTPResponse(
            data: Data(json.utf8),
            statusCode: httpOK,
            headers: [:]
        )
    }

    /// - Parameter pause: What the source does between a busy answer and
    ///   asking once more. Nothing by default, where the app sleeps.
    /// - Parameter cells: The pre-built squares asked before Overpass. None by
    ///   default.
    static func makeSource(
        _ responses: [OverpassHTTPResponse],
        clock: TestClock = TestClock(),
        cells: TrailCellLibrary? = nil,
        onRequest: (@Sendable () -> Void)? = nil,
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in
            // No wait: see `pause` above.
        }
    ) -> (CuratedTrailSource, CuratedTransportStub) {
        let stub = CuratedTransportStub(responses: responses, onRequest: onRequest)
        let source = CuratedTrailSource(
            endpoint: URL(string: "https://overpass.invalid/api/interpreter")!,
            cells: cells,
            clock: clock.read,
            pause: pause,
            transport: { await stub.answer($0) }
        )
        return (source, stub)
    }

    /// Opens `relationID` as a row standing in the middle of ``visibleArea``.
    static func open(_ relationID: Int64, from source: CuratedTrailSource) async throws -> CuratedTrail? {
        try await source.trail(of: relationID, at: visibleArea.coordinate)
    }

    static func search(
        _ source: CuratedTrailSource,
        area: CommunitySearchArea = Self.visibleArea,
        limit: Int = 25
    ) async throws -> [CuratedTrail] {
        try await source.listings(near: area, limit: limit).trails
    }

    @Test("results are nearest first from the search centre")
    func nearestFirst() async throws {
        let (source, _) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])

        let trails = try await Self.search(source)
        let distances = trails.map { trail in
            RouteGeometry.distanceMeters(from: Self.visibleArea.coordinate, to: trail.coordinate)
        }
        #expect(trails.first?.name == "Near Loop")
        #expect(distances == distances.sorted())
    }

    @Test("an area too wide to ask about answers empty and sends no request")
    func tooWideSendsNothing() async throws {
        let (source, stub) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])
        let wide = CommunitySearchArea(
            coordinate: Self.visibleArea.coordinate,
            radiusMeters: CuratedTrailQuery.maximumRadiusMeters * 2
        )

        #expect(try await Self.search(source, area: wide).isEmpty)
        #expect(await stub.requestCount == 0)
    }

    // MARK: - Opening a route

    /// As from a deep link or a stale row.
    @Test("opening a route that was never listed fetches it whole")
    func openingAnUnknownRouteFetchesIt() async throws {
        let (source, stub) = Self.makeSource([Self.ok(Self.geometryBody)])

        let trail = try await Self.open(22, from: source)

        #expect(trail?.name == "Far Path")
        #expect(trail?.tags["route"] == "hiking")
        #expect(trail?.route.count == 2)
        #expect(await stub.bodies.first?.contains("rel(id:22);") == true)
        #expect(try await Self.open(22, from: source) == trail)
        #expect(await stub.requestCount == 1)
    }

    @Test("a route Overpass has nothing for is not asked about twice")
    func absenceIsRemembered() async throws {
        let empty = #"{"elements":[]}"#
        let (source, stub) = Self.makeSource([Self.ok(empty)])

        #expect(try await Self.open(99, from: source) == nil)
        let afterFirst = await stub.requestCount
        #expect(try await Self.open(99, from: source) == nil)

        #expect(afterFirst == 1)
        #expect(await stub.requestCount == 1, "the second tap costs nothing")
    }

    // MARK: - What the cache evicts

    /// Both routes are cached, one is read again, and the browse after it
    /// evicts exactly one of them, which opening it then asks Overpass for.
    @Test("the route a hiker just looked at is not the first one evicted")
    func readingAnEntryKeepsItOutOfTheEvictionWindow() async throws {
        let flood = Self.cacheCapacity - 1
        let (source, stub) = Self.makeSource([
            Self.ok(Self.areaWithLinesBody),
            Self.ok(Self.crowd(of: flood)),
            Self.ok(Self.geometryBody),
        ])
        _ = try await Self.search(source)

        // Read again, so it is no longer the oldest.
        _ = try await Self.open(11, from: source)
        let page = try await Self.search(source, limit: flood)
        #expect(page.count == flood)
        let afterBrowse = await stub.requestCount

        #expect(try await Self.open(11, from: source)?.name == "Near Loop")
        #expect(await stub.requestCount == afterBrowse, "the one that was read survived")
        #expect(try await Self.open(22, from: source)?.name == "Far Path")
        #expect(await stub.requestCount == afterBrowse + 1, "the one that was not did not")
    }

    @Test("another search while CloudKit is pending cannot evict the final page", .timeLimit(.minutes(1)))
    func mergingAPageRestoresItsLines() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.areaWithLinesBody),
            Self.ok(Self.crowd(of: Self.cacheCapacity)),
        ])
        let published = StubCommunityTransport()
        let merged = MergedCommunityTransport(published: published, curated: source)
        let gate = TestGate()
        published.beforeListingsReturn = { await gate.wait() }
        let request = Task {
            try await merged.listings(
                near: Self.visibleArea,
                limit: 1,
                excluding: [],
                scope: .withCuratedTrails,
                firstHalf: { _ in await gate.wait() }
            )
        }
        await settleDelegateHop(until: "the routes to land while CloudKit is still pending") {
            gate.waiting == 2
        }
        do {
            defer { gate.open() }
            let page = try await Self.search(source, limit: Self.cacheCapacity)
            #expect(page.count == Self.cacheCapacity)
        }

        let answer = try await request.value
        let row = try #require(answer.listings.first)
        let detail = try await merged.detail(for: row, downloadingInto: Scratch.path())

        #expect(row.relationID == 11)
        #expect(detail.route == answer.outlines[row.id])
        #expect(await stub.requestCount == 2, "opening a result needs no third request")
    }

    // MARK: - Rate limiting

    @Test("a refused lookup is retried once the deadline expires")
    func aRefusedRouteIsNotRememberedAsAbsent() async throws {
        let clock = TestClock()
        let (source, stub) = Self.makeSource(
            [
                OverpassHTTPResponse(data: Data(), statusCode: Self.httpRateLimited, headers: ["retry-after": "60"]),
                Self.ok(Self.geometryBody),
            ],
            clock: clock
        )

        await #expect(throws: TrailGraphProviderError.self) {
            try await Self.open(22, from: source)
        }
        clock.advance(by: 120)

        #expect(try await Self.open(22, from: source)?.name == "Far Path")
        #expect(await stub.requestCount == 2)
    }

    @Test("a rate limit stops the next request until the clock passes it")
    func rateLimitHoldsAndThenReleases() async throws {
        let clock = TestClock()
        let (source, stub) = Self.makeSource(
            [
                OverpassHTTPResponse(
                    data: Data(),
                    statusCode: Self.httpRateLimited,
                    headers: ["retry-after": "120"]
                ),
                Self.ok(Self.areaWithLinesBody),
            ],
            clock: clock
        )

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }
        let afterRefusal = await stub.requestCount
        #expect(afterRefusal == 1)

        // Still inside the window: refused without spending a request.
        clock.advance(by: 60)
        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }
        #expect(await stub.requestCount == afterRefusal)

        // Past it: asking is allowed again.
        clock.advance(by: 120)
        let trails = try await Self.search(source)
        #expect(!trails.isEmpty)
        #expect(await stub.requestCount > afterRefusal)
    }

    /// What an overloaded Overpass sends on an ordinary day.
    @Test("an HTML page served with HTTP 200 is a typed failure")
    func htmlServedAsSuccessIsTyped() async {
        let (source, _) = Self.makeSource([
            Self.ok("<html><body>rate limited</body></html>"),
        ])

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }
    }
}
