//
//  TrailGraphSquareLibraryDownloadTests.swift
//  OpenHikesTests
//
//  A region of the trail graph a downloaded area covers: read out of the
//  download before the tile server is asked, an empty one as ground with
//  nothing on it, so the recording's provider and the trail maker's have the
//  graph there with no signal. A region no download covers, or whose bytes
//  this build cannot read, is asked of the server as it was before there
//  were downloads. The provider's side is ``OverpassTrailGraphDownloadsTests``.
//
//  Asserted on requests, as the provider's squares are: the point of a
//  download is the request that is not made.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Trail graph square library: downloads")
struct TrailGraphSquareLibraryDownloadTests {
    /// The region `OverpassGraphFixture.alpineRoute` runs through.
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
            downloads: StubDownloadedRegions(regions),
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

    @Test("a region read off the device alone asks the server nothing, and is nothing where no download holds it")
    func downloadedGraphAlone() async {
        let database = StubTrailCellDatabase(cells: [Self.name: Self.served])
        let library = Self.library(database, downloading: [Self.name: Self.square])
        let elsewhere = TrailGraphRegion(zoom: 12, x: Self.region.x + 1, y: Self.region.y)

        #expect(await library.downloadedGraph(for: Self.region)?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(await library.downloadedGraph(for: elsewhere) == nil)
        #expect(database.requests.isEmpty)
    }

    @Test("a copy asked for before a download that holds its region came is superseded, and one since is not")
    func supersededByALaterDownload() {
        let downloads = StubDownloadedRegions()
        let library = TrailGraphSquareLibrary(
            database: StubTrailCellDatabase(),
            downloads: downloads,
            layout: .routing
        )
        let arrival = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(!library.downloadSupersedes(Self.region, readOver: nil), "no download yet")

        downloads.install(Self.square, as: Self.name, at: arrival)

        #expect(library.downloadSupersedes(Self.region, readOver: nil), "asked for with no download")
        #expect(library.downloadSupersedes(Self.region, readOver: arrival.addingTimeInterval(-60)), "an earlier one")
        #expect(!library.downloadSupersedes(Self.region, readOver: arrival), "asked for over this one")
        let elsewhere = TrailGraphRegion(zoom: 12, x: Self.region.x + 1, y: Self.region.y)
        #expect(!library.downloadSupersedes(elsewhere, readOver: nil), "no download holds it")
    }
}
