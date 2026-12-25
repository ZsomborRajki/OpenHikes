//
//  CuratedTrailSourceTests.swift
//  OpenHikesTests
//
//  Most assertions are about a request: how many were made, in what order, and
//  carrying what. The rows would be the same from a source that never cached,
//  or that downloaded every line in the box.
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
/// Internal for `CuratedTrailSourceTests+Geometry`.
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

    private static let center = CLLocationCoordinate2D(latitude: 47.62, longitude: 12.97)
    private static let searchRadius: Double = 10_000

    static var area: CommunitySearchArea {
        CommunitySearchArea(coordinate: center, radiusMeters: searchRadius)
    }

    /// Two named day hikes and a continental path, which the filter drops: see
    /// ``CuratedTrailQuery/maximumSpanMeters``.
    static let listingBody = """
    {"elements":[
        {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking","roundtrip":"yes"},
        "bounds":{"minlat":47.620,"minlon":12.970,"maxlat":47.628,"maxlon":12.980}},
        {"type":"relation","id":22,"tags":{"name":"Far Path","route":"hiking"},
        "bounds":{"minlat":47.700,"minlon":13.050,"maxlat":47.708,"maxlon":13.060}},
        {"type":"relation","id":33,"tags":{"name":"Continental Way","route":"hiking"},
        "bounds":{"minlat":45.000,"minlon":10.000,"maxlat":49.000,"maxlon":15.000}}
    ]}
    """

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

    /// The first `count` routes of ``crowd(of:)`` as a listing pass brings them,
    /// without their lines.
    private static func listedCrowd(_ count: Int) -> [CuratedTrail] {
        (0..<count).map { listed(crowdFirstID + Int64($0)) }
    }

    private static func listed(_ relationID: Int64) -> CuratedTrail {
        CuratedTrail(
            relationID: relationID,
            name: "Listed \(relationID)",
            tags: [:],
            box: TrailCellBounds(south: 47, west: 12, north: 47.008, east: 12.01),
            route: []
        )
    }

    /// Enough answers for the lines of `count` routes, which are asked for in
    /// batches of ``CuratedTrailQuery/geometryBatchLimit``.
    private static func crowdResponses(of count: Int) -> [OverpassHTTPResponse] {
        let batch = CuratedTrailQuery.geometryBatchLimit
        return Array(repeating: ok(crowd(of: count)), count: (count + batch - 1) / batch)
    }

    /// `count` day hikes in one `out geom` answer, for overrunning the cache.
    /// Internal for `CuratedTrailSourceTests+Cells`.
    static func crowd(of count: Int) -> String {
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

    /// A directory per case. The source's own default is the app's `Caches`,
    /// where one run's routes would answer the next run's assertions.
    private static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("curated-trails-\(UUID().uuidString)")
    }

    /// - Parameter directory: Where routes are kept between launches. `nil`,
    ///   the default, keeps none on disk, so that a memory eviction costs a
    ///   request that can be counted.
    /// - Parameter pause: What the source does between a busy answer and
    ///   asking once more. Nothing by default, where the app sleeps.
    /// - Parameter cells: The pre-built squares asked before Overpass. None by
    ///   default.
    static func makeSource(
        _ responses: [OverpassHTTPResponse],
        clock: TestClock = TestClock(),
        directory: URL? = nil,
        cells: TrailCellLibrary? = nil,
        onRequest: (@Sendable () -> Void)? = nil,
        pause: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in
            // No wait: see `pause` above.
        }
    ) -> (CuratedTrailSource, CuratedTransportStub) {
        let stub = CuratedTransportStub(responses: responses, onRequest: onRequest)
        let source = CuratedTrailSource(
            endpoint: URL(string: "https://overpass.invalid/api/interpreter")!,
            directory: directory,
            cells: cells,
            clock: clock.read,
            pause: pause,
            transport: { await stub.answer($0) }
        )
        return (source, stub)
    }

    /// One area search as ``MergedCommunityTransport`` makes it: the listing,
    /// then the lines of the rows there is room for.
    static func search(
        _ source: CuratedTrailSource,
        area: CommunitySearchArea = Self.area,
        limit: Int = 25,
        room: Int? = nil
    ) async throws -> [CuratedTrail] {
        try await completion(source, area: area, limit: limit, room: room).trails
    }

    /// The same search, with what the geometry pass said about itself: a row
    /// kept without its line is not a row dropped.
    static func completion(
        _ source: CuratedTrailSource,
        area: CommunitySearchArea = Self.area,
        limit: Int = 25,
        room: Int? = nil
    ) async throws -> CuratedListing {
        let listed = try await source.listings(near: area, limit: limit).trails
        return try await source.completed(Array(listed.prefix(room ?? limit)))
    }

    // MARK: - The two passes

    /// The second request names only what survived the filter. Lines asked for
    /// over the whole box would give the same rows.
    @Test("a search asks for tags first, then geometry for the survivors only")
    func twoPasses() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
        ])

        let trails = try await Self.search(source)

        let bodies = await stub.bodies
        #expect(bodies.count == 2)
        #expect(bodies[0].contains("out tags bb"))
        #expect(bodies[0].contains("\"name\""))
        #expect(!bodies[0].contains("out geom"))
        #expect(bodies[1].contains("out geom"))
        // Relation 33 is the continental path.
        #expect(bodies[1].contains("11"))
        #expect(bodies[1].contains("22"))
        #expect(!bodies[1].contains("33"))
        #expect(trails.map(\.relationID) == [11, 22])
    }

    @Test("results are nearest first from the search centre")
    func nearestFirst() async throws {
        let (source, _) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
        ])

        let trails = try await Self.search(source)
        let distances = trails.map { trail in
            RouteGeometry.distanceMeters(from: Self.center, to: trail.coordinate)
        }
        #expect(trails.first?.name == "Near Loop")
        #expect(distances == distances.sorted())
    }

    @Test("an area too wide to ask about answers empty and sends no request")
    func tooWideSendsNothing() async throws {
        let (source, stub) = Self.makeSource([Self.ok(Self.listingBody)])
        let wide = CommunitySearchArea(
            coordinate: Self.center,
            radiusMeters: CuratedTrailQuery.maximumRadiusMeters * 2
        )

        #expect(try await Self.search(source, area: wide).isEmpty)
        #expect(await stub.requestCount == 0)
    }

    @Test("a route whose geometry never arrives is dropped, not shown blank")
    func missingGeometryIsDropped() async throws {
        // Geometry for one of the two day hikes only.
        let partial = """
        {"elements":[
            {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking"},
                "bounds":{"minlat":47.620,"minlon":12.970,"maxlat":47.628,"maxlon":12.980},
                "members":[{"type":"way","role":"","geometry":[
                    {"lat":47.620,"lon":12.970},{"lat":47.628,"lon":12.980}]}]}
        ]}
        """
        let (source, _) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(partial),
        ])

        let trails = try await Self.search(source)
        #expect(trails.map(\.relationID) == [11])
    }

    @Test("the limit bounds how many routes geometry is fetched for")
    func limitBoundsTheGeometryPass() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
        ])

        let trails = try await Self.search(source, limit: 1)
        #expect(trails.count == 1)
        let bodies = await stub.bodies
        #expect(bodies[1].contains("11"))
        #expect(!bodies[1].contains("22"))
    }

    // MARK: - The cache

    @Test("a repeated search re-asks for tags but not for geometry")
    func cacheSavesTheGeometryPass() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
            Self.ok(Self.listingBody),
        ])

        _ = try await Self.search(source)
        let afterFirst = await stub.requestCount
        _ = try await Self.search(source)

        #expect(afterFirst == 2)
        #expect(await stub.requestCount == 3)
    }

    @Test("opening a route the list already fetched sends no request")
    func openingACachedRouteIsFree() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
        ])

        _ = try await Self.search(source)
        let afterSearch = await stub.requestCount
        let trail = try await source.trail(of: 11)

        #expect(trail?.name == "Near Loop")
        #expect(await stub.requestCount == afterSearch)
    }

    /// As from a deep link or a stale row.
    @Test("opening a route that was never listed fetches it whole")
    func openingAnUnknownRouteFetchesIt() async throws {
        let (source, stub) = Self.makeSource([Self.ok(Self.geometryBody)])

        let trail = try await source.trail(of: 22)

        #expect(trail?.name == "Far Path")
        #expect(trail?.tags["route"] == "hiking")
        #expect(trail?.route.count == 2)
        #expect(await stub.requestCount == 1)
    }

}

// MARK: - Searching by name, and what the cache keeps

/// An extension only for SwiftLint's limit on a type body.
extension CuratedTrailSourceTests {

    @Test("a title search filters the last answer and sends nothing")
    func titleSearchIsLocal() async throws {
        let (source, stub) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
        ])

        _ = try await Self.search(source)
        let afterSearch = await stub.requestCount
        let matches = await source.trails(matching: "near", near: nil, limit: 25).trails

        #expect(matches.map(\.name) == ["Near Loop"])
        #expect(await stub.requestCount == afterSearch)
    }

    @Test("a title search before any area search answers empty")
    func titleSearchWithoutAnAreaIsEmpty() async {
        let (source, stub) = Self.makeSource([])
        #expect(await source.trails(matching: "near", near: nil, limit: 25).trails.isEmpty)
        #expect(await stub.requestCount == 0)
    }

    @Test("a failed search somewhere else does not leave the old area's rows behind")
    func aFailedSearchClearsTheLastAnswer() async throws {
        let clock = TestClock()
        let (source, _) = Self.makeSource(
            [
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
                OverpassHTTPResponse(
                    data: Data(),
                    statusCode: Self.httpRateLimited,
                    headers: ["retry-after": "120"]
                ),
            ],
            clock: clock
        )
        _ = try await Self.search(source)
        #expect(await !source.trails(matching: "near", near: nil, limit: 25).trails.isEmpty)

        // A long way off, and Overpass refuses.
        let elsewhere = CommunitySearchArea(
            coordinate: CLLocationCoordinate2D(latitude: 56.8, longitude: -5.1),
            radiusMeters: Self.searchRadius
        )
        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source, area: elsewhere)
        }

        #expect(
            await source.trails(matching: "near", near: nil, limit: 25).trails.isEmpty,
            "the Alps are not near Scotland"
        )
    }

    /// This search returns before any request, so it has to forget the rows by
    /// itself.
    @Test("zooming out past the ceiling forgets the last area too")
    func zoomingOutClearsTheLastAnswer() async throws {
        let (source, _) = Self.makeSource([
            Self.ok(Self.listingBody),
            Self.ok(Self.geometryBody),
        ])
        _ = try await Self.search(source)
        let wide = CommunitySearchArea(
            coordinate: Self.center,
            radiusMeters: CuratedTrailQuery.maximumRadiusMeters * 2
        )

        #expect(try await Self.search(source, area: wide).isEmpty)
        #expect(await source.trails(matching: "near", near: nil, limit: 25).trails.isEmpty)
    }

    @Test("re-searching the same area keeps its rows when the refresh fails")
    func aFailedRefreshKeepsTheSameAreasRows() async throws {
        let clock = TestClock()
        let (source, _) = Self.makeSource(
            [
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
                OverpassHTTPResponse(
                    data: Data(),
                    statusCode: Self.httpRateLimited,
                    headers: ["retry-after": "120"]
                ),
            ],
            clock: clock
        )
        _ = try await Self.search(source)

        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await Self.search(source)
        }

        #expect(await source.trails(matching: "near", near: nil, limit: 25).trails.map(\.name) == ["Near Loop"])
    }

    // MARK: - What the cache remembers about nothing

    @Test("a route Overpass has nothing for is not asked about twice")
    func absenceIsRemembered() async throws {
        let empty = #"{"elements":[]}"#
        let (source, stub) = Self.makeSource([Self.ok(empty)])

        #expect(try await source.trail(of: 99) == nil)
        let afterFirst = await stub.requestCount
        #expect(try await source.trail(of: 99) == nil)

        #expect(afterFirst == 1)
        #expect(await stub.requestCount == 1, "the second tap costs nothing")
    }

    // MARK: - What the cache evicts

    /// Both routes are cached, one is read again, and the browse after it
    /// evicts exactly one of them.
    ///
    /// No disk half: an eviction would then cost a file read, and the count of
    /// requests would not show it.
    @Test("the route a hiker just looked at is not the first one evicted")
    func readingAnEntryKeepsItOutOfTheEvictionWindow() async throws {
        let flood = Self.cacheCapacity - 1
        let (source, stub) = Self.makeSource(
            [Self.ok(Self.listingBody), Self.ok(Self.geometryBody)]
                + Self.crowdResponses(of: flood)
                + [Self.ok(Self.geometryBody)]
        )
        _ = try await Self.search(source)

        // Read again, so it is no longer the oldest.
        _ = try await source.trail(of: 11)
        _ = try await source.completed(Self.listedCrowd(flood))
        let afterBrowse = await stub.requestCount

        #expect(try await source.trail(of: 11)?.name == "Near Loop")
        #expect(await stub.requestCount == afterBrowse, "the one that was read survived")
        #expect(try await source.trail(of: 22)?.name == "Far Path")
        #expect(await stub.requestCount == afterBrowse + 1, "the one that was not did not")
    }

    /// More than the cache holds, so the first answers are evicted before the
    /// call ends.
    @Test("one request answers about every relation it was asked, past the cache's size")
    func anAnswerOutlivesItsOwnEviction() async throws {
        let asked = Self.cacheCapacity + 20
        let (source, _) = Self.makeSource(Self.crowdResponses(of: asked))

        let trails = try await source.completed(Self.listedCrowd(asked)).trails

        #expect(trails.count { !$0.route.isEmpty } == asked)
    }

    /// The refusal arrives at the second batch, after the one check made up
    /// front.
    @Test("a refused chunk keeps the lines the chunks before it fetched")
    func aRefusedChunkKeepsTheOnesBeforeIt() async throws {
        let batch = CuratedTrailQuery.geometryBatchLimit
        let (source, stub) = Self.makeSource([
            Self.ok(Self.crowd(of: batch)),
            OverpassHTTPResponse(
                data: Data(),
                statusCode: Self.httpRateLimited,
                headers: ["retry-after": "120"]
            ),
        ])

        let completion = try await source.completed(Self.listedCrowd(batch + 1))

        #expect(completion.trails.count { !$0.route.isEmpty } == batch, "the batch that arrived has its lines")
        #expect(completion.notice == .outage(.rateLimited(retryAfter: 120)))
        #expect(await stub.requestCount == 2, "the second chunk was asked for and refused")
    }

    // MARK: - What survives a launch

    /// Two sources over one directory are what a relaunch looks like.
    @Test("a route downloaded once is not downloaded again after a relaunch")
    func aStoredRouteOutlivesTheSource() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (first, _) = Self.makeSource(
            [Self.ok(Self.listingBody), Self.ok(Self.geometryBody)],
            directory: directory
        )
        _ = try await Self.search(first)

        // Nothing in memory and no response left: only the disk can answer.
        let (second, relaunched) = Self.makeSource([], directory: directory)
        let trail = try await second.trail(of: 11)

        #expect(trail?.name == "Near Loop")
        #expect(await relaunched.requestCount == 0, "a relaunch spends no round trip")
    }

    /// Only those in the area: a cache full of the Alps must not answer a
    /// search in Scotland.
    @Test("routes already on the device answer for the area they are in")
    func storedRoutesAnswerAnAreaWithoutAsking() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (first, _) = Self.makeSource(
            [Self.ok(Self.listingBody), Self.ok(Self.geometryBody)],
            directory: directory
        )
        _ = try await Self.search(first)

        let (second, relaunched) = Self.makeSource([], directory: directory)
        let near = await second.cachedTrails(near: Self.area, limit: 25)
        let elsewhere = await second.cachedTrails(
            near: CommunitySearchArea(
                coordinate: CLLocationCoordinate2D(latitude: 57.0, longitude: -4.0),
                radiusMeters: 20_000
            ),
            limit: 25
        )

        #expect(!near.isEmpty)
        #expect(elsewhere.isEmpty, "the Alps are not an answer about the Highlands")
        #expect(await relaunched.requestCount == 0)
    }

    /// The row stays on screen for as long as the app does, and the system may
    /// empty the caches folder whenever it likes.
    @Test("a route drawn from the device still opens once its file is gone")
    func aRouteDrawnFromDiskOutlivesItsFile() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (first, _) = Self.makeSource(
            [Self.ok(Self.listingBody), Self.ok(Self.geometryBody)],
            directory: directory
        )
        _ = try await Self.search(first)

        let (second, relaunched) = Self.makeSource([], directory: directory)
        let stored = await second.cachedTrails(near: Self.area, limit: 25)
        let row = try #require(try await second.completed(stored).trails.first)
        try FileManager.default.removeItem(at: directory)
        let opened = try await second.trail(of: row.relationID)

        #expect(opened?.route == row.route)
        #expect(await relaunched.requestCount == 0)
    }

    @Test("a rate limit does not discard the lines already in hand")
    func aRateLimitKeepsWhatIsAlreadyCached() async throws {
        let clock = TestClock()
        let (source, stub) = Self.makeSource(
            [
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
                OverpassHTTPResponse(
                    data: Data(),
                    statusCode: Self.httpRateLimited,
                    headers: ["retry-after": "120"]
                ),
            ],
            clock: clock
        )
        _ = try await Self.search(source)

        // One route is cached and one would need a request, which the limit
        // now refuses.
        await #expect(throws: TrailGraphProviderError.self) {
            _ = try await source.trail(of: 99)
        }
        let completion = try await source.completed([Self.listed(11), Self.listed(99)])

        #expect(completion.trails.filter { !$0.route.isEmpty }.map(\.relationID) == [11])
        #expect(await stub.requestCount == 3, "the refusal costs no further round trip")
    }

    // MARK: - Rate limiting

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
                Self.ok(Self.listingBody),
                Self.ok(Self.geometryBody),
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
