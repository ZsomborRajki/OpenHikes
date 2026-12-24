//
//  TrailCellLibraryDownloadTests.swift
//  OpenHikesTests
//
//  A search over ground the hiker downloaded, with nothing to be had from the
//  server: one inside the download is answered, and one that reaches past it
//  offers the download's routes as a part.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Trail cell library: downloaded squares")
struct TrailCellLibraryDownloadTests {
    /// The valley, its two squares and its routes.
    private typealias Valley = TrailCellLibraryTests

    /// No signal: every request fails as a whole.
    private struct NoSignal: Error {}

    private static func makeLibrary(
        _ database: StubTrailCellDatabase,
        downloads: StubDownloadedSquares
    ) -> TrailCellLibrary {
        TrailCellLibrary(server: database, downloads: downloads, directory: nil)
    }

    private static func bytes(_ relations: [TrailCellFile.Relation]) -> Data {
        TrailCellFile(relations: relations).encoded()
    }

    private static func search(_ library: TrailCellLibrary) async throws -> TrailCellAnswer {
        try await library.trails(
            in: [Valley.valley],
            nearest: Valley.valleyCenter,
            limit: CommunityQueryPolicy.resultLimit
        )
    }

    @Test("a search the download covers asks the server nothing, and is answered with no signal")
    func coveredWithNoSignal() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([
            Valley.westSquare: Self.bytes([Valley.nearLoop]),
            // A square of the download with no routes in it is one of its
            // squares all the same.
            Valley.eastSquare: Self.bytes([]),
        ])

        let answer = try await Self.search(Self.makeLibrary(database, downloads: downloads))

        #expect(Valley.offered(answer) == [11])
        #expect(database.requests.isEmpty)
    }

    /// Past the download, the search has no whole answer, and the
    /// download's day hikes are the part it has: they are what the hiker
    /// downloaded, and a search never made over them before has nothing
    /// kept to draw in their place.
    @Test("with no signal, a search that reaches past the download offers the download's routes, as a part")
    func pastWithNoSignal() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([Valley.westSquare: Self.bytes([Valley.nearLoop])])

        let answer = try await Self.search(Self.makeLibrary(database, downloads: downloads))

        #expect(Valley.offeredInPart(answer) == [11])
        #expect(database.requests == [[Valley.eastSquare]])
    }

    /// A server that lists no squares this build reads, of a generation it
    /// has retired, says nothing of the download, which was cut out of the
    /// whole world's.
    @Test("where the server lists no squares, a search reaching past the download offers its routes, as a part")
    func pastWithNoListedSquares() async throws {
        let database = StubTrailCellDatabase(manifest: .absent)
        let downloads = StubDownloadedSquares([Valley.westSquare: Self.bytes([Valley.nearLoop])])

        let answer = try await Self.search(Self.makeLibrary(database, downloads: downloads))

        #expect(Valley.offeredInPart(answer) == [11])
        #expect(database.requests == [[Valley.eastSquare]])
    }

    @Test("with no signal and nothing downloaded or kept, a search is no answer")
    func nothingHeldWithNoSignal() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())

        let answer = try await Self.search(Self.makeLibrary(database, downloads: StubDownloadedSquares()))

        #expect(answer == .unreachable)
    }

    // MARK: - A name typed in the map's search field

    private static func named(_ query: String, in library: TrailCellLibrary) async throws -> [Int64] {
        let answer = try await library.trails(
            named: query,
            around: Valley.aroundTheValley,
            limit: CommunityQueryPolicy.resultLimit
        )
        return answer.trails.map(\.relationID)
    }

    /// The search field asks the squares the same way *Search this area*
    /// does, so a name typed over downloaded ground is found with no signal.
    @Test("a name typed over the download is found with no signal, and the server is asked nothing")
    func aNameOverTheDownload() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([
            Valley.westSquare: Self.bytes([Valley.nearLoop]),
            Valley.eastSquare: Self.bytes([]),
        ])

        let found = try await Self.named("near loop", in: Self.makeLibrary(database, downloads: downloads))

        #expect(found == [11])
        #expect(database.requests.isEmpty)
    }

    /// Where *Search this area* would offer the download's routes as a part,
    /// a name search offers the download's matches as they are: a list of
    /// names claims nothing about the routes that are not on it.
    @Test("with no signal, a name search reaching past the download offers the download's matches")
    func aNameReachingPastTheDownload() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([Valley.westSquare: Self.bytes([Valley.nearLoop])])

        let found = try await Self.named("loop", in: Self.makeLibrary(database, downloads: downloads))

        #expect(found == [11])
        #expect(database.requests == [[Valley.eastSquare]])
    }
}
