//
//  TrailGraphSquareLibraryDownloadTests.swift
//  OpenHikesTests
//
//  A region of the trail graph a downloaded area covers: read out of the
//  download before the tile server is asked, an empty one as ground with
//  nothing on it, so the recording's provider and the trail maker's have the
//  graph there with no signal. A region no download covers, or whose bytes
//  this build cannot read, is asked of the server as it was before there
//  were downloads.
//
//  Asserted on requests, as the provider's squares are: the point of a
//  download is the request that is not made.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// The regions a suite's downloads hold, by name, in place of
/// ``OfflineCountryArchives``.
nonisolated private struct StubDownloadedRegions: DownloadedTrailGraphSquares {
    let regions: [String: Data]

    func trailGraphSquare(named name: String) -> Data? { regions[name] }
}

/// Overpass with no signal: every request fails as a phone's does, and is
/// counted.
nonisolated private final class UnreachableOverpass: Sendable {
    private let count = Mutex(0)

    var requests: Int { count.withLock { $0 } }

    func respond() throws -> OverpassHTTPResponse {
        count.withLock { $0 += 1 }
        throw URLError(.notConnectedToInternet)
    }
}

@Suite("Trail graph square library: downloads")
struct TrailGraphSquareLibraryDownloadTests {
    /// The hut `OverpassGraphFixture.alpineRoute` runs past, and its region.
    static let hut = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
    static let region = TrailGraphSquareLibraryTests.region
    /// The region's name on the tile server, and in a download.
    static let name = RoutingGraphArchive.squareName(for: TrailGraphSquare(x: region.x, y: region.y))
    /// The region as the routing archive holds it, and as the server sends it.
    static let square = TrailGraphSquareFile(ways: [TrailGraphSquareLibraryTests.localPath]).encoded()
    static let served = TrailGraphSquareLibraryTests.found([TrailGraphSquareLibraryTests.localPath])

    private static func library(
        _ database: StubTrailCellDatabase,
        downloading regions: [String: Data]
    ) -> TrailGraphSquareLibrary {
        TrailGraphSquareLibrary(
            database: database,
            downloads: StubDownloadedRegions(regions: regions),
            layout: .routing
        )
    }

    /// The graph `answer` gives, or `nil` for an answer that is not one.
    private static func graph(of answer: TrailGraphSquareAnswer) -> TrailGraph? {
        guard case let .graph(graph, _) = answer else { return nil }
        return graph
    }

    @Test("a region a download covers is read out of it, and the server is asked nothing")
    func downloadAnswers() async {
        let database = StubTrailCellDatabase(cells: [Self.name: .failed])
        let library = Self.library(database, downloading: [Self.name: Self.square])

        let answer = await library.graph(for: Self.region)

        #expect(Self.graph(of: answer)?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(database.requests.isEmpty)
    }

    @Test("an empty region a download covers is ground with nothing on it, not a question for the server")
    func emptyRegion() async {
        let database = StubTrailCellDatabase(cells: [Self.name: Self.served])
        let library = Self.library(database, downloading: [Self.name: TrailGraphSquareFile(ways: []).encoded()])

        let answer = await library.graph(for: Self.region)

        #expect(Self.graph(of: answer)?.edges.isEmpty == true)
        #expect(database.requests.isEmpty)
    }

    @Test("a region no download covers is asked of the server as it was before")
    func uncoveredAsksTheServer() async {
        let database = StubTrailCellDatabase(cells: [Self.name: Self.served])
        let elsewhere = RoutingGraphArchive.squareName(for: TrailGraphSquare(x: Self.region.x + 1, y: Self.region.y))
        let library = Self.library(database, downloading: [elsewhere: TrailGraphSquareFile(ways: []).encoded()])

        let answer = await library.graph(for: Self.region)

        #expect(Self.graph(of: answer)?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(database.requests == [[Self.name]])
    }

    @Test("a downloaded region this build cannot read is asked of the server instead")
    func unreadableDownload() async {
        let database = StubTrailCellDatabase(cells: [Self.name: Self.served])
        let library = Self.library(database, downloading: [Self.name: Data("not a region".utf8)])

        let answer = await library.graph(for: Self.region)

        #expect(Self.graph(of: answer)?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(database.requests == [[Self.name]])
    }

    /// The whole of why the file is downloaded: with neither the tile server
    /// nor Overpass to ask, a provider handed the library still has the
    /// region, kept as any region it read.
    @Test("with no signal, a provider has the graph of ground a download covers, and asks no one")
    func providerWithNoSignal() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("trail-graph-downloads-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let overpass = UnreachableOverpass()
        let provider = OverpassTrailGraphProvider(
            directory: directory,
            squares: Self.library(database, downloading: [Self.name: Self.square]),
            transport: { _ in try overpass.respond() }
        )

        let assembled = try await provider.assembledGraph(covering: [Self.hut])

        #expect(assembled.failure == nil, "no region went unread")
        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(await provider.hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(database.requests.isEmpty)
        #expect(overpass.requests == 0)
    }
}
