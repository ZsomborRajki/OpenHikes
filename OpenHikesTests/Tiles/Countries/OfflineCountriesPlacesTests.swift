//
//  OfflineCountriesPlacesTests.swift
//  OpenHikesTests
//
//  An area's places: the squares of the places archive round it, which every
//  download takes beside its map, so a place search there is answered with no
//  signal. An area already down when its build gained them brings them, and
//  only them, the next time the list is read, as it brings its day hikes and
//  its trail graph; and of two areas that cover a square, the newer build's
//  answers.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: places")
struct OfflineCountriesPlacesTests {
    /// The square Ljubljana is in, and one far from any area here.
    nonisolated private static let ljubljana = name(at: 46.05, 14.5)
    nonisolated private static let elsewhere = name(at: -22.9, -43.2)

    /// The name of the square a point is in, as the library asks for it.
    nonisolated private static func name(at latitude: Double, _ longitude: Double) -> String {
        let point = TrailCellBounds(south: latitude, west: longitude, north: latitude, east: longitude)
        return PlaceSquareGrid.squares(covering: point).map(PlaceSquareGrid.recordName(for:)).first ?? ""
    }

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )

    /// The places' file of an area holding `bytes` for Ljubljana's square.
    nonisolated private static func places(_ bytes: Data) -> Data {
        guard let tile = SquareArchive.places.tile(named: ljubljana) else {
            Issue.record("Ljubljana's square is no tile")
            return Data()
        }
        return OfflineCountryFixture.archive(
            [VectorTileAddress(z: tile.zoom, x: tile.x, y: tile.y): bytes],
            maximumZoom: tile.zoom,
            minimumZoom: tile.zoom
        )
    }

    private static let castle = PlaceSquareFile(places: [
        PlaceSquareLibraryTests.node(7, 46.049, 14.508, ["tourism": "viewpoint", "name": "Ljubljanski grad"]),
    ]).encoded()

    @Test("an area's download takes its places, and the archives answer for the squares they cover")
    func downloadedWithTheMap() async throws {
        let places = Self.places(Self.castle)
        let slovenia = OfflineCountryFixture.country(bytes: basemap, places: places)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])

            harness.countries.download(slovenia)
            #expect(Set(harness.downloader.requests.map(\.key.role)) == [.basemap, .places])
            try harness.land([.basemap: basemap, .places: places])
            await settleDelegateHop(until: "the map has the area") { !harness.archives.isEmpty }

            let found = harness.archives.placeSquares(named: [Self.ljubljana, Self.elsewhere])
            #expect(found == [Self.ljubljana: Self.castle], "a square no area covers is left out")
        }
    }

    @Test("an area down before its build listed its places brings them, and only them, at the next read of the list")
    func gainedByABuildAlreadyDown() async throws {
        let places = Self.places(Self.castle)
        let mapOnly = OfflineCountryFixture.country(bytes: basemap)
        let withPlaces = OfflineCountryFixture.country(bytes: basemap, places: places)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [mapOnly])
            harness.countries.download(mapOnly)
            try harness.land([.basemap: basemap])
            await settleDelegateHop(until: "the area is down") {
                harness.countries.isInstalled("SI") && harness.countries.downloads["SI"] == nil
            }
            let asked = harness.downloader.requests.count

            harness.server.serve(OfflineCountryFixture.manifest([withPlaces]))
            await harness.countries.refreshList()

            #expect(harness.downloader.requests.dropFirst(asked).map(\.key.role) == [.places])
            #expect(harness.countries.isDrawn("SI"), "the map is drawn while they come")
            try harness.land([.places: places])
            await settleDelegateHop(until: "the area has its places") {
                harness.countries.downloads["SI"] == nil
                    && !harness.archives.placeSquares(named: [Self.ljubljana]).isEmpty
            }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .places])
            #expect(harness.store.installed().first?.country == withPlaces)
            #expect(harness.countries.addition(to: "SI") == nil, "nothing is left to offer")
        }
    }

    @Test("of two areas that cover a square, the newer build's answers")
    func newerBuildAnswers() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let older = OfflineCountryFixture.country(bytes: basemap, build: "20261117")
            let newer = OfflineCountryFixture.northernCountry(bytes: basemap)
            func area(
                _ country: OfflineCountryManifest.Country,
                build: String,
                holding bytes: Data
            ) throws -> OfflineCountryArchives.Country {
                var listed = country
                listed.build = build
                let url = directory.appending(path: "\(country.id)-places-\(build).pmtiles")
                try Self.places(bytes).write(to: url)
                let base = directory.appending(path: "\(country.id)-\(build).pmtiles")
                try basemap.write(to: base)
                return OfflineCountryArchives.Country(
                    id: country.id,
                    bounds: country.bounds,
                    basemap: try PMTilesArchive(contentsOf: base),
                    extras: nil,
                    record: OfflineCountryStore.Record(country: listed, installedAt: .now),
                    places: try PMTilesArchive(contentsOf: url)
                )
            }
            let archives = OfflineCountryArchives()
            archives.replace(with: [
                try area(older, build: "20261117", holding: Data("older".utf8)),
                try area(newer, build: "20261201", holding: Data("newer".utf8)),
            ])

            #expect(archives.placeSquares(named: [Self.ljubljana]) == [Self.ljubljana: Data("newer".utf8)])
        }
    }
}
