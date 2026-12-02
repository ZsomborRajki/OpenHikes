//
//  OfflineCountryTerrainMapTests.swift
//  OpenHikesTests
//
//  A downloaded country on OpenHikes Terrain. The country is the map, and
//  the relief is drawn from heights that are a file of their own: there
//  where the country was downloaded with its elevation, and otherwise to be
//  fetched. So the cases are what the tile is with the heights on the
//  device, with them a request away, and with no signal to ask over. The
//  responses are `StubTileProtocol`'s, which is process-wide, so the suite
//  is serialized.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("Offline countries: OpenHikes Terrain", .serialized)
struct OfflineCountryTerrainMapTests {
    /// Zoom 14's tile over Ljubljana, inside the fixture's Slovenia.
    private static let inside = VectorTileAddress(z: 14, x: 8851, y: 5825)
    private static let key = "\(TileProvider.openHikesTerrain.id)/\(inside.z)/\(inside.x)/\(inside.y)"
    private static let ownLand = "#F4F3EC"
    // swiftlint:disable force_unwrapping
    private let rasterURL = URL(string: "https://raster.example.invalid/tile.png")!
    private var sources: [String: VectorTileSource] {
        let planet = VectorTileSource(archiveURL: URL(string: "https://vector.example.invalid/planet")!, maximumZ: 15)
        return [TileProvider.openStreetMap.id: planet, TileProvider.openHikesTerrain.id: planet]
    }
    // swiftlint:enable force_unwrapping

    private var landTile: Data {
        VectorTileFixture.data([
            .init(name: "earth", features: [
                .init(
                    type: .polygon,
                    properties: ["kind": .string("earth")],
                    geometry: VectorTileFixture.rectangle(x: 0...VectorTileFixture.grid, y: 0...VectorTileFixture.grid)
                ),
            ]),
        ])
    }

    private func slovenia(in directory: URL) throws -> OfflineCountryArchives.Country {
        let bytes = OfflineCountryFixture.archive([Self.inside: landTile], maximumZoom: 14)
        let file = directory.appending(path: "SI-20261117.pmtiles")
        try bytes.write(to: file)
        let country = OfflineCountryFixture.country(bytes: bytes, build: "20261117")
        return OfflineCountryArchives.Country(
            id: "SI",
            bounds: country.bounds,
            basemap: try PMTilesArchive(contentsOf: file),
            extras: nil,
            record: OfflineCountryStore.Record(country: country, installedAt: .now)
        )
    }

    /// A hillside in shadow all over, under the tile.
    private static var ground: [ElevationSquare: ElevationSquareFile?] {
        ReliefFixture.squares(under: inside) { latitude, longitude in
            1200 + (latitude - 46.05) * 20_000 - (longitude - 14.5) * 14_000
        }
    }

    private func has(_ image: TileImage?, _ hex: String) -> Bool {
        image?.cgImage.map { VectorTileFixture.image($0, has: hex) } ?? false
    }

    /// A cache over a downloaded Slovenia whose tile server answers nothing,
    /// with `relief` to read heights from, handed to `body`.
    private func withSlovenia(
        relief: ReliefSquares,
        reachable: Bool = true,
        _ body: (StubbedTileCache) async throws -> Void
    ) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            let stub = StubbedTileCache(
                reachable: reachable,
                vectorSources: sources,
                countryArchives: archives,
                relief: relief
            )
            defer { stub.tearDown() }
            StubTileProtocol.respond { _ in .status(503) }
            archives.replace(with: [try slovenia(in: directory)])
            try await body(stub)
        }
    }

    @Test("a country downloaded with its heights draws the terrain map shaded, with no request at all")
    func downloadedHeightsShadeTheCountry() async throws {
        let downloaded = StubDownloadedElevationSquares(
            Self.ground.compactMapValues { $0?.encoded() }
        )
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let library = ElevationSquareLibrary(database: database, downloads: downloaded, directory: nil)

        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub in
            let shaded = await stub.cache.loadTile(forKey: Self.key, url: rasterURL)

            #expect(shaded != nil && !has(shaded, Self.ownLand), "drawn, and in shadow all over")
            #expect(stub.isBrowsed(Self.key), "filed as the tile")
            #expect(StubTileProtocol.requests.isEmpty && database.requests.isEmpty)
        }
    }

    @Test("a country without its heights fetches them, and draws its own tile shaded once they are in")
    func missingHeightsAreFetched() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub in
            let shaded = await stub.cache.loadTile(forKey: Self.key, url: rasterURL)

            #expect(shaded != nil && !has(shaded, Self.ownLand))
            #expect(stub.isBrowsed(Self.key))
            #expect(!database.requests.isEmpty, "the heights were asked for")
            #expect(StubTileProtocol.requests.isEmpty, "and the map was not: the country has it")
        }
    }

    @Test("with no signal a country without its heights still draws its map, flat, and keeps it in no tier")
    func noSignalDrawsTheMapWithoutRelief() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub in
            let flat = await stub.cache.loadTile(forKey: Self.key, url: rasterURL)

            #expect(has(flat, Self.ownLand), "the terrain map's own land, unshaded")
            #expect(!stub.isBrowsed(Self.key) && !stub.isSaved(Self.key))
            #expect(database.requests.isEmpty && StubTileProtocol.requests.isEmpty)
        }
    }

    @Test("heights that will not come leave the country's tile drawn flat and kept in no tier")
    func unfetchedHeightsLeaveTheTileProvisional() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground)
        database.fail(with: URLError(.timedOut))

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub in
            let flat = await stub.cache.loadTile(forKey: Self.key, url: rasterURL)

            #expect(has(flat, Self.ownLand))
            #expect(!stub.isBrowsed(Self.key))
            #expect(StubTileProtocol.requests.isEmpty, "the map still came from the country")
        }
    }

    @Test("the OpenHikes map's tile of the same country asks for no heights")
    func lightMapAsksForNone() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground)
        let light = "\(TileProvider.openStreetMap.id)/\(Self.inside.z)/\(Self.inside.x)/\(Self.inside.y)"

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub in
            let plain = await stub.cache.loadTile(forKey: light, url: rasterURL)

            #expect(has(plain, "#F2EFE9"))
            #expect(database.requests.isEmpty && StubTileProtocol.requests.isEmpty)
        }
    }

    @Test("the countries answer for a tile of a map with relief by what the device holds of its heights")
    func answersByWhatIsHeld() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            archives.replace(with: [try slovenia(in: directory)])
            let (library, _) = ReliefFixture.library(holding: Self.ground)
            let relief = ReliefSquares(library: library)
            let drawing = OfflineCountryDrawing(
                sources: VectorTileArchives(sources: sources),
                archives: archives,
                relief: relief
            )

            #expect(drawing.answer(forKey: Self.key, mayFetch: true) == .awaitsHeights)
            guard case .provisional = drawing.answer(forKey: Self.key, mayFetch: false) else {
                Issue.record("without its heights, and nobody to ask, the tile is drawn and not kept")
                return
            }
            guard case .png = await drawing.fetched(forKey: Self.key) else {
                Issue.record("with its heights fetched, the tile is the tile")
                return
            }
            guard case .png = drawing.answer(forKey: Self.key, mayFetch: false) else {
                Issue.record("and from then on the device holds them")
                return
            }
            let outside = "\(TileProvider.openHikesTerrain.id)/14/100/100"
            #expect(drawing.answer(forKey: outside, mayFetch: true) == nil, "a tile no country holds")
            #expect(await drawing.fetched(forKey: outside) == nil)
            let light = "\(TileProvider.openStreetMap.id)/\(Self.inside.z)/\(Self.inside.x)/\(Self.inside.y)"
            #expect(await drawing.fetched(forKey: light) == nil, "a map with no relief waits for no heights")
        }
    }
}
