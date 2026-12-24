//
//  PlaceSquareLibraryDownloadTests.swift
//  OpenHikesTests
//
//  A place search over ground the hiker downloaded, with no signal: one inside
//  the download is answered, one that reaches past it is not, and what the
//  device offers before any search answers includes the download.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Place square library: downloaded squares")
struct PlaceSquareLibraryDownloadTests {
    /// The valley, its two squares and its places.
    private typealias Valley = PlaceSquareLibraryTests

    /// No signal: every request fails as a whole.
    private struct NoSignal: Error {}

    private static func makeLibrary(
        _ database: StubTrailCellDatabase,
        downloads: StubDownloadedSquares
    ) -> PlaceSquareLibrary {
        PlaceSquareLibrary(server: database, downloads: downloads, directory: nil)
    }

    private static func bytes(_ places: [PlaceSquareFile.Place]) -> Data {
        PlaceSquareFile(places: places).encoded()
    }

    @Test("a search the download covers asks the server nothing, and is answered with no signal")
    func coveredWithNoSignal() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([Valley.valleySquare: Self.bytes([Valley.summit, Valley.spring])])

        let answer = try await Self.makeLibrary(database, downloads: downloads)
            .places(in: [Valley.valley], showing: Valley.everything)

        #expect(Valley.offered(answer) == [1, 2])
        #expect(database.requests.isEmpty)
    }

    /// A square of the download with no places in it is one of its squares
    /// all the same: ground with nothing mapped on it, said with no signal.
    @Test("an empty square of the download is an answer of none")
    func emptySquareIsAnAnswer() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([Valley.valleySquare: Self.bytes([])])

        let answer = try await Self.makeLibrary(database, downloads: downloads)
            .places(in: [Valley.valley], showing: Valley.everything)

        #expect(Valley.offered(answer).isEmpty)
        #expect(database.requests.isEmpty)
    }

    /// Past the download, the squares have no whole answer, so the search is
    /// Overpass's as it always was; what the device holds, the download's
    /// places among them, is what a refused search stands in with.
    @Test("with no signal, a search reaching past the download is no answer, and the download is what the device holds")
    func pastWithNoSignal() async throws {
        let database = StubTrailCellDatabase()
        database.fail(with: NoSignal())
        let downloads = StubDownloadedSquares([Valley.valleySquare: Self.bytes([Valley.summit, Valley.spring])])
        let library = Self.makeLibrary(database, downloads: downloads)

        let answer = try await library.places(in: [Valley.straddling], showing: Valley.everything)
        let held = await library.keptPlaces(near: Valley.valleyArea, showing: Valley.everything, limit: 10)

        guard case .unreachable = answer else {
            Issue.record("a search past the download gave an answer with no signal: \(answer)")
            return
        }
        #expect(database.requests == [[Valley.eastSquare]])
        #expect(held.compactMap(\.osm?.elementID).sorted() == [1, 2])
    }

    /// What *Add Place* offers before its search answers, with nothing kept
    /// from any search at all.
    @Test("the places a download holds are the device's own, with nothing kept and nothing asked")
    func keptPlacesReadTheDownload() async {
        let database = StubTrailCellDatabase()
        let downloads = StubDownloadedSquares([Valley.valleySquare: Self.bytes([Valley.summit, Valley.farFall])])

        let held = await Self.makeLibrary(database, downloads: downloads)
            .keptPlaces(near: Valley.valleyArea, showing: Valley.everything, limit: 10)

        #expect(held.compactMap(\.osm?.elementID) == [1], "the waterfall stands outside the area")
        #expect(database.requests.isEmpty)
    }

    /// What a refused search stands in with is read of the kinds switched on,
    /// before the nearest are counted, so the car parks round the middle of
    /// the area do not take a summit's place and leave nothing to offer once
    /// parking is filtered out.
    @Test("the places a download holds are read of the kinds asked for, before the nearest are counted")
    func keptPlacesOfTheKindsAsked() async {
        let database = StubTrailCellDatabase()
        // Car parks all round the middle of the area, and the summit at its
        // southern edge, further out than every one of them.
        let carParks = (0..<12).map { index in
            Valley.node(100 + Int64(index), 47.62 + Double(index) * 0.0005, 12.90, ["amenity": "parking"])
        }
        let downloads = StubDownloadedSquares([Valley.valleySquare: Self.bytes(carParks + [Valley.summit])])
        var shown = Valley.everything
        shown.remove(.parking)

        let held = await Self.makeLibrary(database, downloads: downloads)
            .keptPlaces(near: Valley.valleyArea, showing: shown, limit: 10)

        #expect(held.compactMap(\.osm?.elementID) == [1])
    }
}
