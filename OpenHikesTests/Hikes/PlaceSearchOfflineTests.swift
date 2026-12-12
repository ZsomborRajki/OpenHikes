//
//  PlaceSearchOfflineTests.swift
//  OpenHikesTests
//
//  Place discovery in an area the hiker downloaded, with no signal: a
//  freshly downloaded area, nothing kept from any search before, and both
//  ways to the network refused, the places' squares on the tile server and
//  Overpass. *Search this area* still offers the area's places, of the kinds
//  switched on, as places the trail takes, and *Add Place* still offers the
//  hut the hiker stands at, from the download alone.
//
//  The area comes down through the model as a hiker's would, into a store of
//  the suite's own, with stand-ins for the tile server's list and the
//  background session, and the place search reads what that opened. The
//  network is the case's own refusals, for the reason the repository's
//  *Deliberate test seams* section gives.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

// The coordinates are the fixture and have no better names than their own
// digits.
// swiftlint:disable no_magic_numbers

@MainActor
@Suite("Place search in a downloaded area with no signal")
struct PlaceSearchOfflineTests {
    /// Under Triglav: the summit, the hut below it, a spring and a viewpoint,
    /// all in the one square the search reads.
    private static let triglav = PlaceSquareLibraryTests.node(
        1, 46.3785, 13.8369, ["natural": "peak", "name": "Triglav", "ele": "2864"]
    )
    private static let kredarica = PlaceSquareLibraryTests.place(
        .way, 2, 46.3794, 13.8492, ["tourism": "alpine_hut", "name": "Triglavski dom na Kredarici"]
    )
    private static let spring = PlaceSquareLibraryTests.node(3, 46.3712, 13.8431, ["natural": "spring"])
    private static let viewpoint = PlaceSquareLibraryTests.node(4, 46.3735, 13.8301, ["tourism": "viewpoint"])

    /// The map the hiker searches, round the summit.
    private static let region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 46.378, longitude: 13.84),
        span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
    )

    /// Where the hiker stands to add a place: fifty metres north of the hut.
    private static let atTheHut = CLLocationCoordinate2D(latitude: 46.3794 + 0.00045, longitude: 13.8492)

    private static let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8822, y: 5814): Data("z14".utf8)],
        maximumZoom: 14
    )

    /// The area's places file: the square under Triglav with its four
    /// places, and the square east of it, with none.
    private static func placesFile() -> Data {
        let point = TrailCellBounds(south: 46.378, west: 13.84, north: 46.378, east: 13.84)
        guard let square = PlaceSquareGrid.squares(covering: point).first,
              let tile = SquareArchive.places.tile(named: PlaceSquareGrid.recordName(for: square)),
              let east = SquareArchive.places.tile(
                  named: PlaceSquareGrid.recordName(for: PlaceSquare(row: square.row, column: square.column + 1))
              )
        else {
            Issue.record("Triglav's square is no tile")
            return Data()
        }
        let places = [triglav, kredarica, spring, viewpoint]
        return OfflineCountryFixture.archive(
            [
                VectorTileAddress(z: tile.zoom, x: tile.x, y: tile.y): PlaceSquareFile(places: places).encoded(),
                VectorTileAddress(z: east.zoom, x: east.x, y: east.y): PlaceSquareFile(places: []).encoded(),
            ],
            maximumZoom: tile.zoom,
            minimumZoom: tile.zoom
        )
    }

    /// A place search with no signal: neither the places' squares on the
    /// tile server nor Overpass answers, and nothing was kept from before.
    private struct NoSignal {
        let squares: StubTrailCellDatabase
        let overpass: CuratedTransportStub
        let source: TrailPointSource

        init(reading downloads: (any DownloadedPlaceSquares)?, in directory: URL) {
            let refusing = StubTrailCellDatabase()
            refusing.fail(with: URLError(.notConnectedToInternet))
            let refused = CuratedTransportStub(responses: [])
            squares = refusing
            overpass = refused
            source = TrailPointSource(
                pause: { _ in /* nothing waits in a suite */ },
                directory: directory.appending(path: "store", directoryHint: .isDirectory),
                squares: PlaceSquareLibrary(
                    database: refusing,
                    downloads: downloads,
                    directory: directory.appending(path: "squares", directoryHint: .isDirectory),
                    clock: TestClock().read
                ),
                transport: { request in
                    _ = await refused.answer(request)
                    throw URLError(.notConnectedToInternet)
                }
            )
        }
    }

    /// Slovenia downloaded with its places, through the model.
    private static func downloadedArea(in directory: URL) async throws -> OfflineCountryArchives {
        let places = placesFile()
        let slovenia = OfflineCountryFixture.country(bytes: basemap, places: places)
        let harness = await OfflineCountryHarness.make(
            in: directory.appending(path: "countries", directoryHint: .isDirectory),
            offering: [slovenia]
        )
        harness.countries.download(slovenia)
        try harness.land([.basemap: basemap, .places: places])
        await settleDelegateHop(until: "the area is down and open") {
            harness.countries.downloads["SI"] == nil && !harness.archives.isEmpty
        }
        return harness.archives
    }

    /// What *Search this area* hands the trail, one batch an answer.
    private final class Delivered {
        var batches: [[TrailPlace]] = []
    }

    private static func searchThisArea(
        with source: TrailPointSource,
        hiding hidden: Set<TrailPlaceSymbol>,
        over map: MKCoordinateRegion = region
    ) async -> (finder: TrailPointFinder, delivered: Delivered) {
        let filter = TrailPlaceFilter(defaults: nil)
        for symbol in hidden { filter.setShows(false, symbol) }
        let finder = TrailPointFinder(source: source, filter: filter)
        let delivered = Delivered()
        finder.onFound { delivered.batches.append($0) }
        finder.regionDidSettle(map)
        finder.search(along: [], avoiding: [])
        await finder.task?.value
        return (finder, delivered)
    }

    @Test("Search this area offers the download's places of the kinds switched on, asking nothing")
    func searchThisAreaFromTheDownload() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let network = NoSignal(reading: try await Self.downloadedArea(in: directory), in: directory)

            let (finder, delivered) = await Self.searchThisArea(with: network.source, hiding: [.viewpoint, .water])

            #expect(delivered.batches.count == 1)
            let offered = delivered.batches.last ?? []
            let ids = offered.compactMap(\.osm?.elementID).sorted()
            #expect(ids == [1, 2], "the summit and the hut, and no other kind")
            #expect(Set(offered.map(\.name)) == ["Triglav", "Triglavski dom na Kredarici"])
            let takeable = offered.allSatisfy { $0.osm?.elementType != nil && $0.symbol != nil }
            #expect(takeable, "each a place the trail takes")
            #expect(finder.notice == nil, "an answer, with nothing to apologize for")
            #expect(network.squares.requests.isEmpty)
            #expect(await network.overpass.requestCount == 0)
        }
    }

    @Test("the source answers each kind asked for from the download, and no other")
    func sourceAnswersByKind() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let network = NoSignal(reading: try await Self.downloadedArea(in: directory), in: directory)
            let area = CommunitySearchArea(coordinate: Self.region.center, radiusMeters: 2000)

            let water = try await network.source.places(near: area, showing: [.water])
            let views = try await network.source.places(near: area, showing: [.viewpoint, .summit])

            #expect(water.compactMap(\.osm?.elementID) == [3])
            #expect(water.first?.symbol == .water)
            #expect(views.compactMap(\.osm?.elementID).sorted() == [1, 4])
            #expect(network.squares.requests.isEmpty)
            #expect(await network.overpass.requestCount == 0)
        }
    }

    @Test("Add Place offers the hut the hiker stands at, from the download, at once and as the search's answer")
    func addPlaceFromTheDownload() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let network = NoSignal(reading: try await Self.downloadedArea(in: directory), in: directory)
            let area = NearbyPlaceSuggestions.area(around: Self.atTheHut)

            let before = await network.source.cachedPlaces(
                near: area,
                showing: Set(TrailPlaceSymbol.allCases),
                limit: TrailPointQuery.maximumStoredResults
            )
            let finder = NearbyPlaceFinder()
            await finder.start(around: Self.atTheHut, excluding: [], from: network.source).value

            #expect(before.compactMap(\.osm?.elementID) == [2], "what is offered before the search answers")
            #expect(finder.suggestions.map(\.name) == ["Triglavski dom na Kredarici"])
            #expect(finder.suggestions.first?.osm?.elementType == "way")
            #expect(finder.outage == nil)
            #expect(await network.overpass.requestCount == 0)
        }
    }

    /// The same search over the same ground with nothing downloaded: what the
    /// cases above stand against.
    @Test("with nothing downloaded, the same search with no signal is refused and offers nothing")
    func nothingDownloaded() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let network = NoSignal(reading: nil, in: directory)

            let (finder, delivered) = await Self.searchThisArea(with: network.source, hiding: [])

            #expect(delivered.batches.last?.isEmpty == true)
            #expect(finder.notice == .outage(.unavailable))
            #expect(await network.overpass.requestCount == 1)
        }
    }

    /// A map that reaches past the download has no whole answer with no
    /// signal, so the search is refused and stands in with what the device
    /// holds. Those are read of the kinds switched on, before any limit is
    /// spent: read of every kind, the car parks nearest the middle took the
    /// whole stand-in, and the finder then filtered them all out, leaving the
    /// map empty under the caption.
    @Test("a refused search stands in with the download's places of the kinds switched on, however many others")
    func refusedSearchStandsInWithTheKindsShown() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            typealias Valley = PlaceSquareLibraryTests
            // More car parks round the middle of the map than a stand-in
            // reads, and one summit further out, all in the downloaded square.
            var places = (0..<(TrailPointQuery.maximumStoredResults + 50)).map { index in
                Valley.node(
                    1000 + Int64(index),
                    47.62 + Double(index % 10) * 0.0004,
                    12.97 - Double(index / 10) * 0.0004,
                    ["amenity": "parking"]
                )
            }
            places.append(Valley.node(1, 47.63, 12.93, ["natural": "peak", "name": "Watzmann"]))
            let downloads = StubDownloadedPlaceSquares([Valley.valleySquare: PlaceSquareFile(places: places).encoded()])
            let network = NoSignal(reading: downloads, in: directory)
            // In the downloaded square, reaching over 13°E into one it lacks.
            let map = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 47.62, longitude: 12.97),
                span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.1)
            )

            let (finder, delivered) = await Self.searchThisArea(with: network.source, hiding: [.parking], over: map)

            #expect(network.squares.requests == [[Valley.eastSquare]], "the map reaches past the download")
            #expect(finder.notice == .outage(.unavailable))
            #expect(delivered.batches.last?.compactMap(\.osm?.elementID) == [1], "the summit stands in")
        }
    }
}

// swiftlint:enable no_magic_numbers
