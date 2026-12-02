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
    /// The zoom 14 tile just south of Ljubljana's, inside the fixture's
    /// Slovenia: one with no mark for a height along one of its lines
    /// (``VectorTileContourFigures``), whose halo would be the palest thing
    /// on a hillside in shadow.
    private static let inside = VectorTileAddress(z: 14, x: 8851, y: 5826)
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

    /// Whether `rgb`, as the fixture packs a color, is the terrain map's
    /// land as it is drawn with nothing over it, to within a rounding.
    private static func isBareLand(_ rgb: Int) -> Bool {
        let land = VectorTileFixture.color(ownLand)
        return [16, 8, 0].allSatisfy { shift in abs((rgb >> shift) & 0xFF - (land >> shift) & 0xFF) <= 3 }
    }

    /// A cache over a downloaded Slovenia whose tile server answers nothing,
    /// with `relief` to read heights from, handed to `body`.
    private func withSlovenia(
        relief: ReliefSquares,
        reachable: Bool = true,
        power: PowerState = PowerState(),
        _ body: (StubbedTileCache) async throws -> Void
    ) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            let stub = StubbedTileCache(
                reachable: reachable,
                vectorSources: sources,
                power: power,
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

    // MARK: - The map ahead of its heights

    /// What the map asks before it waits for a slot to make a request in:
    /// the country's tile is on the disk, so it is drawn now, and the
    /// heights are the refresh the map asks for behind it. A slow elevation
    /// request is then a tile whose relief arrives late, not an empty square.
    @Test("a country's tile is drawn at once, ahead of the heights it is still to fetch, and shaded when they arrive")
    func countryTileIsDrawnAheadOfItsHeights() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub in
            guard case let .stale(flat) = await stub.cache.loadStoredTileResult(forKey: Self.key) else {
                Issue.record("the country's map is drawn before its heights are asked for")
                return
            }
            #expect(has(flat, Self.ownLand), "the country's map, without relief yet")
            #expect(database.requests.isEmpty, "drawn before anything was asked of the network")
            #expect(stub.cache.memoryImage(forKey: Self.key) != nil, "and in the memory tier, where a draw finds it")
            #expect(!stub.isBrowsed(Self.key), "but not kept as the tile")

            guard case let .loaded(shaded) = await stub.cache.refreshStaleTileResult(forKey: Self.key, url: rasterURL)
            else {
                Issue.record("the refresh fetches the heights and draws the tile")
                return
            }
            #expect(!has(shaded, Self.ownLand), "in shadow all over, now")
            #expect(!database.requests.isEmpty)
            #expect(stub.isBrowsed(Self.key), "and this one is the tile")
            #expect(StubTileProtocol.requests.isEmpty, "the map itself never left the country's file")
        }
    }

    @Test("nothing is drawn ahead where nothing is owed: no signal, heights on the device, or a map with no relief")
    func nothingAheadWhereNothingIsOwed() async throws {
        let (library, _) = ReliefFixture.library(holding: Self.ground)
        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub in
            // The load itself draws this one, flat and not kept.
            #expect(await stub.cache.loadStoredTileResult(forKey: Self.key) == nil)
        }

        let held = StubDownloadedElevationSquares(Self.ground.compactMapValues { $0?.encoded() })
        let downloaded = ElevationSquareLibrary(database: StubTrailCellDatabase(), downloads: held, directory: nil)
        try await withSlovenia(relief: ReliefSquares(library: downloaded)) { stub in
            // And this one whole, at once.
            #expect(await stub.cache.loadStoredTileResult(forKey: Self.key) == nil)
            let light = "\(TileProvider.openStreetMap.id)/\(Self.inside.z)/\(Self.inside.x)/\(Self.inside.y)"
            #expect(await stub.cache.loadStoredTileResult(forKey: light) == nil)
        }
    }

    /// Whether a country's tile waits for its heights and whether the load
    /// then asks for them are one question, asked of the network once. In
    /// Low Power Mode a load ahead of need may ask for nothing while a tile
    /// somebody is looking at may: a load of the first kind that was told
    /// the tile could wait, by the second kind's answer, came back with
    /// nothing, though the country holds the tile.
    @Test("a load that may ask the network for nothing still draws the country's tile, without the heights it lacks")
    func oneAnswerFromTheNetworkForBothHalves() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.ground)
        let conserving = PowerState(isLowPowerModeEnabled: true)

        try await withSlovenia(relief: ReliefSquares(library: library), power: conserving) { stub in
            let ahead = await stub.cache.loadTileResult(forKey: Self.key, url: rasterURL, purpose: .speculative)

            #expect(has(ahead.image, Self.ownLand), "the country's map, flat, rather than nothing")
            #expect(ahead.disposition == .loaded)
            #expect(database.requests.isEmpty && StubTileProtocol.requests.isEmpty, "and nothing was asked")
            #expect(!stub.isBrowsed(Self.key), "not kept: its heights are still owed")

            // The tile somebody is looking at may ask, and is shaded.
            let looking = await stub.cache.loadTileResult(forKey: Self.key, url: rasterURL, purpose: .interactive)
            #expect(looking.image != nil)
        }
    }

    // MARK: - A tile on the country's edge

    /// The country's heights reach a few kilometres past its outline, and a
    /// tile's ground can reach further: this one's is in two columns of
    /// squares, and the download brought the western one. With no signal
    /// the country's side of the tile keeps its relief.
    @Test("with no signal a tile short of a square keeps the relief of the squares the country brought")
    func edgeTileKeepsTheReliefThereIs() async throws {
        let slope = Self.ground
        let east = try #require(slope.keys.map(\.column).max())
        #expect(Set(slope.keys.map(\.column)).count > 1, "the tile's ground is in more than one column of squares")
        let brought = slope.filter { $0.key.column != east }.compactMapValues { $0?.encoded() }
        let database = StubTrailCellDatabase()
        let library = ElevationSquareLibrary(
            database: database,
            downloads: StubDownloadedElevationSquares(brought),
            directory: nil
        )

        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub in
            let drawn = try #require(await stub.cache.loadTile(forKey: Self.key, url: rasterURL))
            let image = try #require(drawn.cgImage)
            let west = VectorTileFixture.colors(of: image, in: CGRect(x: 40, y: 200, width: 60, height: 60))
            let far = VectorTileFixture.colors(of: image, in: CGRect(x: 480, y: 200, width: 24, height: 60))

            #expect(!west.contains(where: Self.isBareLand), "the country's side is shaded")
            #expect(far.allSatisfy(Self.isBareLand), "the ground past its heights is not")
            #expect(!stub.isBrowsed(Self.key), "and the tile is not kept: the rest is fetched when it can be")
            #expect(database.requests.isEmpty && StubTileProtocol.requests.isEmpty)
        }
    }

    @Test("a square that will not come leaves the country's tile with the relief of the others, and not kept")
    func unfetchedSquareLeavesTheRest() async throws {
        let slope = Self.ground
        let east = try #require(slope.keys.map(\.column).max())
        let (library, database) = ReliefFixture.library(holding: slope)
        for square in slope.keys where square.column == east {
            database.hold(.failed, as: ElevationSquareGrid.recordName(for: square))
        }

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub in
            let drawn = try #require(await stub.cache.loadTile(forKey: Self.key, url: rasterURL))
            let image = try #require(drawn.cgImage)
            let west = VectorTileFixture.colors(of: image, in: CGRect(x: 40, y: 200, width: 60, height: 60))

            #expect(!west.contains(where: Self.isBareLand))
            #expect(has(drawn, Self.ownLand), "flat where the square is missing")
            #expect(!stub.isBrowsed(Self.key))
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
