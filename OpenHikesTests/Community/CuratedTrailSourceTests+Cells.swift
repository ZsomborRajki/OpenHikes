//
//  CuratedTrailSourceTests+Cells.swift
//  OpenHikesTests
//
//  A search the pre-built squares answer: Overpass is asked nothing, and what
//  comes back is what Overpass would have said.
//
//  Like the rest of the suite this is asserted on requests, because the point
//  of the squares is the request that is not made — a version that fetched
//  them and then asked Overpass anyway would draw exactly these rows, half a
//  minute later. The other half is the case with both sources in it: the same
//  relations as an Overpass answer and as a square have to become the same
//  routes, which is what lets everything after the first request — the cache,
//  the map's lines, the hike that is opened — not know which of the two it
//  was.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

// The coordinates of five routes, which are the fixture and have no better
// names than their own digits.
// swiftlint:disable no_magic_numbers

extension CuratedTrailSourceTests {
    /// The two squares within reach of ``visibleArea``, and routes for them.
    private enum Squares {
        static let west = "trails1_550_771"
        static let east = "trails1_550_772"

        /// ``geometryBody``'s two routes, as a square holds them.
        static let nearLoop = TrailCellFile.Relation(
            id: 11,
            tags: ["name": "Near Loop", "route": "hiking", "roundtrip": "yes"],
            ways: [way("", [(47.62, 12.97), (47.628, 12.98)])]
        )
        static let farPath = TrailCellFile.Relation(
            id: 22,
            tags: ["name": "Far Path", "route": "hiking"],
            ways: [way("", [(47.7, 13.05), (47.708, 13.06)])]
        )

        /// A route with a branch off it, which only the role tells from the
        /// route: two ways that join, and an `alternative` leaving the joint.
        static let forkedRidge = TrailCellFile.Relation(
            id: 55,
            tags: ["name": "Forked Ridge", "route": "hiking", "network": "lwn"],
            ways: [
                way("", [(47.61, 12.95), (47.615, 12.96)]),
                way("", [(47.615, 12.96), (47.62, 12.965)]),
                way("alternative", [(47.615, 12.96), (47.63, 12.99)]),
            ]
        )
        /// Two pieces of one length that do not join: nothing to draw.
        static let brokenPath = TrailCellFile.Relation(
            id: 44,
            tags: ["name": "Broken Path", "route": "hiking"],
            ways: [
                way("", [(47.61, 12.96), (47.615, 12.965)]),
                way("", [(47.625, 12.985), (47.63, 12.99)]),
            ]
        )
        /// A path that starts on the map and ends in another country.
        static let continentalWay = TrailCellFile.Relation(
            id: 33,
            tags: ["name": "Continental Way", "route": "hiking"],
            ways: [way("", [(47.6, 12.94), (49, 15)])]
        )

        /// More routes than an ordinary page holds, each a step further
        /// east of the valley's middle than the one before.
        static let crowd: [TrailCellFile.Relation] = (0..<30).map { index in
            let longitude = 12.97 + Double(index) * 0.001
            return TrailCellFile.Relation(
                id: Int64(100 + index),
                tags: ["name": "Crowd \(index)", "route": "hiking"],
                ways: [way("", [(47.62, longitude), (47.621, longitude)])]
            )
        }

        static func way(_ role: String, _ points: [(Double, Double)]) -> TrailCellFile.Way {
            TrailCellFile.Way(role: role, points: points.map { TrailCellFixture.point($0.0, $0.1) })
        }
    }

    /// A map 120 km across around the valley: wider than Overpass is asked
    /// about, and inside the app's own ceiling.
    private static var regionArea: CommunitySearchArea {
        CommunitySearchArea(
            coordinate: visibleArea.coordinate,
            radiusMeters: 60_000,
            visibleSpan: CommunitySearchArea.Span(latitudeDelta: 1.08, longitudeDelta: 1.6)
        )
    }

    /// The same four relations ``Squares`` holds, as Overpass answers them:
    /// the box of each is the extent of its ways, which is the box a square's
    /// reader works out.
    private static let sameRoutesFromOverpass = """
    {"elements":[
        {"type":"relation","id":11,"tags":{"name":"Near Loop","route":"hiking","roundtrip":"yes"},
        "bounds":{"minlat":47.62,"minlon":12.97,"maxlat":47.628,"maxlon":12.98},
        "members":[{"type":"way","role":"","geometry":[
            {"lat":47.62,"lon":12.97},{"lat":47.628,"lon":12.98}]}]},
        {"type":"relation","id":55,"tags":{"name":"Forked Ridge","route":"hiking","network":"lwn"},
        "bounds":{"minlat":47.61,"minlon":12.95,"maxlat":47.63,"maxlon":12.99},
        "members":[
            {"type":"way","role":"","geometry":[{"lat":47.61,"lon":12.95},{"lat":47.615,"lon":12.96}]},
            {"type":"way","role":"","geometry":[{"lat":47.615,"lon":12.96},{"lat":47.62,"lon":12.965}]},
            {"type":"way","role":"alternative","geometry":[{"lat":47.615,"lon":12.96},{"lat":47.63,"lon":12.99}]}]},
        {"type":"relation","id":44,"tags":{"name":"Broken Path","route":"hiking"},
        "bounds":{"minlat":47.61,"minlon":12.96,"maxlat":47.63,"maxlon":12.99},
        "members":[
            {"type":"way","role":"","geometry":[{"lat":47.61,"lon":12.96},{"lat":47.615,"lon":12.965}]},
            {"type":"way","role":"","geometry":[{"lat":47.625,"lon":12.985},{"lat":47.63,"lon":12.99}]}]},
        {"type":"relation","id":33,"tags":{"name":"Continental Way","route":"hiking"},
        "bounds":{"minlat":47.6,"minlon":12.94,"maxlat":49,"maxlon":15},
        "members":[{"type":"way","role":"","geometry":[{"lat":47.6,"lon":12.94},{"lat":49,"lon":15}]}]}
    ]}
    """

    /// As many routes as the memory keeps, so that remembering them pushes out
    /// everything before.
    private static let otherRoutes: [CuratedTrail] = (0..<100).map { index in
        CuratedTrail(
            relationID: Int64(1000 + index),
            name: "Elsewhere \(index)",
            tags: [:],
            box: GridBox(south: 46, west: 11, north: 46.01, east: 11.01),
            route: []
        )
    }

    /// A source whose squares are `server`'s, and the Overpass it falls back
    /// to. The library keeps nothing on disk, so every search is a request to
    /// the stub and a case can count them.
    private static func makeSource(
        squares server: StubSquareServer,
        overpass responses: [OverpassHTTPResponse] = []
    ) -> (CuratedTrailSource, CuratedTransportStub) {
        makeSource(responses, cells: TrailCellLibrary(server: server, directory: nil))
    }

    private static var squaresOfTheValley: StubSquareServer {
        StubSquareServer(cells: [
            Squares.west: TrailCellFixture.found([Squares.nearLoop]),
            Squares.east: TrailCellFixture.found([Squares.farPath]),
        ])
    }

    // MARK: - The request that is not made

    @Test("a search the squares answer asks Overpass nothing")
    func theSquaresAnswer() async throws {
        let server = Self.squaresOfTheValley
        let (source, overpass) = Self.makeSource(squares: server)

        let listing = try await source.listings(near: Self.visibleArea, limit: 25)

        #expect(listing.trails.map(\.relationID) == [11])
        #expect(listing.trails.allSatisfy { $0.route.count > 1 }, "the rows arrive with their lines")
        #expect(listing.notice == nil)
        #expect(server.requests == [[Squares.west, Squares.east]])
        #expect(await overpass.requestCount == 0)
    }

    @Test("a route the squares offered is opened without asking anybody")
    func whatTheSquaresOfferedIsKept() async throws {
        let server = Self.squaresOfTheValley
        let (source, overpass) = Self.makeSource(squares: server)

        _ = try await Self.search(source, area: Self.visibleArea)
        let opened = try await Self.open(11, from: source)

        #expect(opened?.name == "Near Loop")
        #expect(server.requests.count == 1)
        #expect(await overpass.requestCount == 0)
    }

    /// The row is still on screen, and there may be no signal to ask over.
    @Test("a route that has left the memory is opened from the square this device kept")
    func aForgottenRouteIsReadFromItsSquare() async throws {
        let server = Self.squaresOfTheValley
        let (source, overpass) = Self.makeSource(
            [],
            cells: TrailCellLibrary(server: server, directory: Scratch.path())
        )
        let row = try #require(try await Self.search(source, area: Self.visibleArea).first)
        await source.remember(Self.otherRoutes[...])

        let opened = try await source.trail(of: row.relationID, at: row.coordinate)

        #expect(opened == row)
        #expect(server.requests.count == 1, "only the search asked for squares")
        #expect(await overpass.requestCount == 0)
    }

    /// The middle of a route on the line between two squares can be worked out
    /// on either side of it.
    @Test("a route filed in the square next door is found there")
    func aRouteIsFoundAcrossASquaresEdge() async throws {
        let server = StubSquareServer(cells: [Squares.east: TrailCellFixture.found([Squares.nearLoop])])
        let (source, overpass) = Self.makeSource(
            [],
            cells: TrailCellLibrary(server: server, directory: Scratch.path())
        )
        let row = try #require(try await Self.search(source, area: Self.visibleArea).first)
        await source.remember(Self.otherRoutes[...])

        #expect(try await source.trail(of: row.relationID, at: row.coordinate) == row)
        #expect(await overpass.requestCount == 0)
    }

    /// Overpass can have drawn the row from a newer revision than the square's.
    @Test("a route whose square holds another revision than its row is asked of Overpass")
    func anotherRevisionInTheSquareIsNotOpened() async throws {
        let (source, overpass) = Self.makeSource(
            [Self.ok(Self.geometryBody)],
            cells: TrailCellLibrary(server: Self.squaresOfTheValley, directory: Scratch.path())
        )
        let row = try #require(try await Self.search(source, area: Self.visibleArea).first)
        await source.remember(Self.otherRoutes[...])
        let moved = CLLocationCoordinate2D(
            latitude: row.coordinate.latitude + 0.0001,
            longitude: row.coordinate.longitude
        )

        _ = try await source.trail(of: row.relationID, at: moved)

        #expect(await overpass.requestCount == 1)
    }

    @Test("a route no square here holds is asked of Overpass")
    func aRouteInNoSquareIsAskedOfOverpass() async throws {
        let (source, overpass) = Self.makeSource(
            [Self.ok(Self.geometryBody)],
            cells: TrailCellLibrary(server: Self.squaresOfTheValley, directory: Scratch.path())
        )

        #expect(try await Self.open(22, from: source)?.name == "Far Path")
        #expect(await overpass.requestCount == 1)
    }

    @Test("a county-sized map draws its routes from the squares alone")
    func aCountyUsesTheSquares() async throws {
        let server = Self.squaresOfTheValley
        let (source, overpass) = Self.makeSource(squares: server)

        let listing = try await source.listings(near: Self.county, limit: 25)

        #expect(listing.trails.map(\.relationID) == [11, 22], "nearest first, as an Overpass answer is")
        #expect(listing.trails.allSatisfy { $0.route.count > 1 })
        #expect(server.requests.count == 1)
        #expect(await overpass.requestCount == 0)
    }

    /// The answer the squares can give that Overpass never could quickly.
    /// Asking Overpass to confirm it would bring the wait back for every
    /// search beside a lake.
    @Test("no trails in the squares is an answer, and Overpass is not asked to confirm it")
    func noTrailsIsAnAnswer() async throws {
        let (source, overpass) = Self.makeSource(squares: StubSquareServer(manifest: .complete))

        let listed = try await source.listings(near: Self.visibleArea, limit: 25).trails

        #expect(listed.isEmpty)
        #expect(await overpass.requestCount == 0)
    }

    // MARK: - A search only the squares can answer

    @Test("a wide search the squares answer offers as many rows as it was asked for")
    func aWideSearchOffersAsManyRowsAsWereAskedFor() async throws {
        let server = StubSquareServer(cells: [Squares.west: TrailCellFixture.found(Squares.crowd)])
        let (source, overpass) = Self.makeSource(squares: server)
        let page = CommunityQueryPolicy.resultLimit(for: Self.regionArea)

        let listing = try await source.listings(near: Self.regionArea, limit: page)

        #expect(listing.trails.map(\.relationID) == Squares.crowd.map(\.id), "all thirty, nearest first")
        #expect(listing.trails.allSatisfy { $0.route.count > 1 })
        #expect(listing.notice == nil)
        #expect(await overpass.requestCount == 0)
    }

    @Test(
        "a wide search the squares cannot answer fails, and Overpass is asked nothing",
        arguments: [TrailCellFetch.Manifest.absent, .unread]
    )
    func aWideSearchIsNotPutToOverpass(manifest: TrailCellFetch.Manifest) async throws {
        let (source, overpass) = Self.makeSource(
            squares: StubSquareServer(manifest: manifest),
            overpass: [Self.ok(Self.areaWithLinesBody)]
        )

        await #expect(throws: CuratedTrailSearchRefusal.widerThanOverpassIsAsked) {
            try await source.listings(near: Self.regionArea, limit: 50)
        }
        #expect(await overpass.requestCount == 0)
    }

    @Test("a wide search with no squares to ask fails the same way")
    func aWideSearchWithoutSquares() async throws {
        let (source, overpass) = Self.makeSource([Self.ok(Self.areaWithLinesBody)])

        await #expect(throws: CuratedTrailSearchRefusal.widerThanOverpassIsAsked) {
            try await source.listings(near: Self.regionArea, limit: 50)
        }
        #expect(await overpass.requestCount == 0)
    }

    /// Not *no trails here*, which is a claim about the place, and not
    /// *busy*, which is about Overpass and would be untrue of it.
    @Test("a wide search that failed reads as trails that could not be had")
    func aRefusedWideSearchIsAnOutage() {
        #expect(CuratedTrailOutage(CuratedTrailSearchRefusal.widerThanOverpassIsAsked) == .unavailable)
    }

    // MARK: - Where the squares have no answer

    @Test("where the squares do not reach, Overpass is asked as it always was")
    func whereTheSquaresDoNotReach() async throws {
        let (source, overpass) = Self.makeSource(
            squares: StubSquareServer(manifest: .absent),
            overpass: [Self.ok(Self.areaWithLinesBody)]
        )

        let trails = try await Self.search(source, area: Self.visibleArea)

        #expect(trails.map(\.relationID) == [11, 22])
        #expect(await overpass.requestCount == 1)
    }

    /// Both squares the search needs came back, and without Far Path. Taking
    /// them for the answer would offer one route; Overpass has both.
    @Test("squares out of no listed archive are not the answer, even when every one the search needs is there")
    func squaresOfNoListedArchiveAreNotTheAnswer() async throws {
        let server = StubSquareServer(
            manifest: .absent,
            cells: [
                Squares.west: TrailCellFixture.found([Squares.nearLoop]),
                Squares.east: TrailCellFixture.found([Squares.brokenPath]),
            ]
        )
        let (source, overpass) = Self.makeSource(squares: server, overpass: [Self.ok(Self.areaWithLinesBody)])

        let trails = try await Self.search(source, area: Self.visibleArea)

        #expect(trails.map(\.relationID) == [11, 22])
        #expect(await overpass.requestCount == 1)
    }

    @Test("squares that cannot be read send the search to Overpass")
    func squaresThatCannotBeRead() async throws {
        let server = Self.squaresOfTheValley
        server.fail(with: URLError(.timedOut))
        let (source, overpass) = Self.makeSource(squares: server, overpass: [Self.ok(Self.areaWithLinesBody)])

        let trails = try await Self.search(source, area: Self.visibleArea)

        #expect(trails.map(\.relationID) == [11, 22])
        #expect(await overpass.requestCount == 1)
    }

    /// The routes an earlier search found are no answer for the area, because
    /// nothing records which areas were listed. One of them still opens.
    @Test("with the squares and Overpass both out of reach, the search fails, also where an earlier one found routes")
    func bothOutOfReach() async throws {
        let server = Self.squaresOfTheValley
        server.fail(with: URLError(.timedOut))
        let (source, overpass) = Self.makeSource(
            squares: server,
            overpass: [
                Self.ok(Self.areaWithLinesBody),
                OverpassHTTPResponse(data: Data(), statusCode: Self.httpRateLimited, headers: [:]),
            ]
        )
        let found = try await Self.search(source, area: Self.visibleArea)

        await #expect(throws: TrailGraphProviderError.self) {
            try await source.listings(near: Self.visibleArea, limit: 25)
        }
        let opened = try await Self.open(11, from: source)

        #expect(found.map(\.relationID) == [11, 22], "precondition: Overpass answered the first search")
        #expect(opened == found.first)
        #expect(await overpass.requestCount == 2, "opening it asked nothing")
    }

    // MARK: - One answer, from either

    @Test("the same relations become the same routes, from a square and from Overpass")
    func aSquareAndOverpassAgree() async throws {
        let relations = [Squares.nearLoop, Squares.forkedRidge, Squares.brokenPath, Squares.continentalWay]
        let (fromSquares, _) = Self.makeSource(
            squares: StubSquareServer(cells: [Squares.west: TrailCellFixture.found(relations)])
        )
        let (fromOverpass, _) = Self.makeSource([Self.ok(Self.sameRoutesFromOverpass)])

        let squares = try await Self.search(fromSquares, area: Self.visibleArea)
        let overpass = try await Self.search(fromOverpass, area: Self.visibleArea)

        #expect(overpass.map(\.relationID) == [55, 11], "the broken path and the continental one are not offered")
        #expect(squares == overpass)
        #expect(squares.first?.route.count == 3, "the ridge is its two main ways, and not the branch off them")
    }
}

// swiftlint:enable no_magic_numbers
