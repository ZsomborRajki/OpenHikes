//
//  OfflineCountryTerrainMapTests.swift
//  OpenHikesTests
//
//  A downloaded country on a map with relief. The country is the map, and
//  the relief is drawn from heights that are a file of their own: there
//  where the country was downloaded with its elevation, and otherwise to be
//  fetched. So the cases are what the tile is with the heights on the
//  device, with them a request away, and with no signal to ask over.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("Offline countries: maps with relief")
struct OfflineCountryTerrainMapTests {
    /// The zoom 14 tile just south of Ljubljana's, inside the fixture's
    /// Slovenia: one with no mark for a height along one of its lines
    /// (``VectorTileContourFigures``), whose halo would be the palest thing
    /// on a hillside in shadow.
    private static let inside = VectorTileAddress(z: 14, x: 8851, y: 5826)
    private static let key = key(for: .openHikesTerrain)
    private static let ownLand = "#F4F3EC"
    private let source = VectorTileServerFixture.source

    private static func key(for map: TileProvider) -> String {
        "\(map.id)/\(inside.z)/\(inside.x)/\(inside.y)"
    }

    /// A hillside in shadow all over, under the tile.
    private static var ground: [ElevationSquare: ElevationSquareFile?] {
        ReliefFixture.squares(under: inside) { latitude, longitude in
            1200 + (latitude - 46.05) * 20_000 - (longitude - 14.5) * 14_000
        }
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
        _ body: (TileSandbox) async throws -> Void
    ) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            let stub = TileSandbox(
                reachable: reachable,
                scripted: true,
                vectorSource: source,
                power: power,
                countryArchives: archives,
                relief: relief
            )
            defer { stub.tearDown() }
            StubTileProtocol.respond { _ in .status(503) }
            archives.replace(with: [try OfflineCountryFixture.slovenia(in: directory, tile: Self.inside)])
            try await body(stub)
        }
    }

    @Test("one country downloaded with its heights draws both Terrain and Paper without a request")
    func downloadedHeightsShadeTheCountry() async throws {
        let downloaded = StubDownloadedSquares(
            Self.ground.compactMapValues { $0?.encoded() }
        )
        let server = StubSquareServer()
        server.fail(with: URLError(.notConnectedToInternet))
        let library = ElevationSquareLibrary(server: server, downloads: downloaded, directory: nil)

        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub async throws in
            let paperKey = Self.key(for: .openHikesPaper)
            let terrain = try #require(await stub.cache.loadTile(forKey: Self.key))
            let paper = try #require(await stub.cache.loadTile(forKey: paperKey))
            #expect(try !VectorTileFixture.image(terrain, has: Self.ownLand))
            #expect(try !VectorTileFixture.image(paper, has: "#FBF3DF"), "in shadow all over")
            let middle = CGRect(x: 200, y: 200, width: 100, height: 100)
            let normal = try VectorTileFixture.colors(of: #require(terrain.cgImage), in: middle)
            let printed = try VectorTileFixture.colors(of: #require(paper.cgImage), in: middle)
            #expect(printed != normal)
            #expect(stub.isBrowsed(Self.key) && stub.isBrowsed(paperKey), "each filed under its own key")
            #expect(StubTileProtocol.requests.isEmpty && server.requests.isEmpty)
        }
    }

    @Test("a country without its heights fetches them, and draws its own tile shaded once they are in")
    func missingHeightsAreFetched() async throws {
        let (library, server) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub async throws in
            let shaded = await stub.cache.loadTile(forKey: Self.key)

            #expect(try shaded != nil && !VectorTileFixture.image(shaded, has: Self.ownLand))
            #expect(stub.isBrowsed(Self.key))
            #expect(!server.requests.isEmpty, "the heights were asked for")
            #expect(StubTileProtocol.requests.isEmpty, "and the map was not: the country has it")
        }
    }

    @Test("with no signal a country without its heights still draws its own map flat", arguments: [
        (TileProvider.openHikesTerrain, "#F4F3EC"), (.openHikesPaper, "#FBF3DF"),
    ])
    func noSignalDrawsTheMapWithoutRelief(map: TileProvider, land: String) async throws {
        let (library, server) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub async throws in
            let tileKey = Self.key(for: map)
            let flat = await stub.cache.loadTile(forKey: tileKey)

            #expect(try VectorTileFixture.image(flat, has: land), "the map's own land, unshaded")
            #expect(!stub.isBrowsed(tileKey) && !stub.isSaved(tileKey))
            #expect(server.requests.isEmpty && StubTileProtocol.requests.isEmpty)
        }
    }

    @Test(
        "a deletion turns away a country's tile whose heights are being fetched if it takes the tile, and no other",
        arguments: [false, true]
    )
    func deletionWhileTheHeightsAreFetched(takesTheTile: Bool) async throws {
        let (library, server) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub async in
            let cache = stub.cache
            let name = Self.key
            let deleted = takesTheTile ? name : "osm/14/1/1@2.0"
            // Weakly, because the cache holds what holds the server.
            server.whileRequestsAreOut { [weak cache] in cache?.removeTiles(forKeys: [deleted]) }

            let loaded = await cache.loadTileResult(forKey: name)

            #expect(loaded.disposition == (takesTheTile ? .failed : .loaded))
            #expect((cache.memoryImage(forKey: name) == nil) == takesTheTile)
            #expect(stub.isBrowsed(name) != takesTheTile)
        }
    }

    @Test("heights that will not come leave the country's tile drawn flat and kept in no tier")
    func unfetchedHeightsLeaveTheTileProvisional() async throws {
        let (library, server) = ReliefFixture.library(holding: Self.ground)
        server.fail(with: URLError(.timedOut))

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub async throws in
            let flat = await stub.cache.loadTile(forKey: Self.key)

            #expect(try VectorTileFixture.image(flat, has: Self.ownLand))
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
        let (library, server) = ReliefFixture.library(holding: Self.ground)

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub async throws in
            guard case let .stale(flat) = await stub.cache.loadStoredTileResult(forKey: Self.key) else {
                Issue.record("the country's map is drawn before its heights are asked for")
                return
            }
            #expect(try VectorTileFixture.image(flat, has: Self.ownLand), "the country's map, without relief yet")
            #expect(server.requests.isEmpty, "drawn before anything was asked of the network")
            #expect(stub.cache.memoryImage(forKey: Self.key) != nil, "and in the memory tier, where a draw finds it")
            #expect(!stub.isBrowsed(Self.key), "but not kept as the tile")

            guard case let .loaded(shaded) = await stub.cache.refreshStaleTileResult(forKey: Self.key)
            else {
                Issue.record("the refresh fetches the heights and draws the tile")
                return
            }
            #expect(try !VectorTileFixture.image(shaded, has: Self.ownLand), "in shadow all over, now")
            #expect(!server.requests.isEmpty)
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

        let held = StubDownloadedSquares(Self.ground.compactMapValues { $0?.encoded() })
        let downloaded = ElevationSquareLibrary(server: StubSquareServer(), downloads: held, directory: nil)
        try await withSlovenia(relief: ReliefSquares(library: downloaded)) { stub in
            // And this one whole, at once.
            #expect(await stub.cache.loadStoredTileResult(forKey: Self.key) == nil)
            let light = "\(TileProvider.openStreetMap.id)/\(Self.inside.z)/\(Self.inside.x)/\(Self.inside.y)"
            #expect(await stub.cache.loadStoredTileResult(forKey: light) == nil)
        }
    }

    /// Whether a country's tile waits for its heights and whether the load
    /// then asks for them are one question, asked of the network once. A
    /// load told the tile could wait, and then refused the request by Low
    /// Data Mode, would come back with nothing, though the country holds the
    /// tile. Low Power Mode stays on throughout, and refuses neither load:
    /// somebody is looking at the tile.
    @Test("a load that may ask the network for nothing still draws the country's tile, without the heights it lacks")
    func oneAnswerFromTheNetworkForBothHalves() async throws {
        let (library, server) = ReliefFixture.library(holding: Self.ground)
        let conserving = PowerState(isLowPowerModeEnabled: true)

        try await withSlovenia(relief: ReliefSquares(library: library), power: conserving) { stub async throws in
            stub.cache.setNetworkConditions(TileNetworkConditions(isOnline: true, isConstrained: true))
            let refused = await stub.cache.loadTileResult(forKey: Self.key)

            #expect(
                try VectorTileFixture.image(refused.image, has: Self.ownLand),
                "the country's map, flat, rather than nothing"
            )
            #expect(refused.disposition == .loaded)
            #expect(server.requests.isEmpty && StubTileProtocol.requests.isEmpty, "and nothing was asked")
            #expect(!stub.isBrowsed(Self.key), "not kept: its heights are still owed")

            // With Low Data Mode off the same load may ask, and is shaded.
            stub.cache.setNetworkConditions(TileNetworkConditions(isOnline: true))
            let allowed = await stub.cache.loadTileResult(forKey: Self.key)
            #expect(allowed.image != nil)
            #expect(try !VectorTileFixture.image(allowed.image, has: Self.ownLand), "in shadow all over, now")
            #expect(!server.requests.isEmpty, "the heights were asked for")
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
        let server = StubSquareServer()
        let library = ElevationSquareLibrary(
            server: server,
            downloads: StubDownloadedSquares(brought),
            directory: nil
        )

        try await withSlovenia(relief: ReliefSquares(library: library), reachable: false) { stub in
            let drawn = try #require(await stub.cache.loadTile(forKey: Self.key))
            let image = try #require(drawn.cgImage)
            let west = try VectorTileFixture.colors(of: image, in: CGRect(x: 40, y: 200, width: 60, height: 60))
            let far = try VectorTileFixture.colors(of: image, in: CGRect(x: 480, y: 200, width: 24, height: 60))

            #expect(!west.contains(where: Self.isBareLand), "the country's side is shaded")
            #expect(far.allSatisfy(Self.isBareLand), "the ground past its heights is not")
            #expect(!stub.isBrowsed(Self.key), "and the tile is not kept: the rest is fetched when it can be")
            #expect(server.requests.isEmpty && StubTileProtocol.requests.isEmpty)
        }
    }

    @Test("a square that will not come leaves the country's tile with the relief of the others, and not kept")
    func unfetchedSquareLeavesTheRest() async throws {
        let slope = Self.ground
        let east = try #require(slope.keys.map(\.column).max())
        let (library, server) = ReliefFixture.library(holding: slope)
        for square in slope.keys where square.column == east {
            server.hold(.failed, as: ElevationSquareGrid.recordName(for: square))
        }

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub in
            let drawn = try #require(await stub.cache.loadTile(forKey: Self.key))
            let image = try #require(drawn.cgImage)
            let west = try VectorTileFixture.colors(of: image, in: CGRect(x: 40, y: 200, width: 60, height: 60))

            #expect(!west.contains(where: Self.isBareLand))
            #expect(try VectorTileFixture.image(drawn, has: Self.ownLand), "flat where the square is missing")
            #expect(!stub.isBrowsed(Self.key))
        }
    }

    @Test("the OpenHikes map's tile of the same country asks for no heights")
    func lightMapAsksForNone() async throws {
        let (library, server) = ReliefFixture.library(holding: Self.ground)
        let light = "\(TileProvider.openStreetMap.id)/\(Self.inside.z)/\(Self.inside.x)/\(Self.inside.y)"

        try await withSlovenia(relief: ReliefSquares(library: library)) { stub async throws in
            let plain = await stub.cache.loadTile(forKey: light)

            #expect(try VectorTileFixture.image(plain, has: "#F2EFE9"))
            #expect(server.requests.isEmpty && StubTileProtocol.requests.isEmpty)
        }
    }

    @Test("the countries answer for a tile of a map with relief by what the device holds of its heights")
    func answersByWhatIsHeld() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            archives.replace(with: [try OfflineCountryFixture.slovenia(in: directory, tile: Self.inside)])
            let (library, _) = ReliefFixture.library(holding: Self.ground)
            let relief = ReliefSquares(library: library)
            let drawing = OfflineCountryDrawing(
                sources: VectorTileArchives(source: source, providerIDs: TileProvider.vectorProviderIDs),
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
