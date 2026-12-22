//
//  VectorTileTerrainMapTests.swift
//  OpenHikesTests
//
//  `TileCache` with OpenHikes Terrain beside the OpenHikes map on one
//  vector archive: the same tile, drawn in the terrain map's colors with
//  the light and shadow of its ground over them. The heights are a fourth
//  thing a tile is drawn from, and the cases here are what becomes of the
//  tile when they are there, when they will not come, and when the cache has
//  nowhere to read them. The responses are `StubTileProtocol`'s, which is
//  process-wide, so the suite is serialized.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("OpenHikes Terrain's tiles", .serialized)
struct VectorTileTerrainMapTests {
    private static let light = TileProvider.openStreetMap.id
    private static let terrain = TileProvider.openHikesTerrain.id
    /// A tile with no mark for a height along one of its lines
    /// (``VectorTileContourFigures``), whose halo would be the palest thing
    /// on a hillside in shadow.
    private static let tile = VectorTileAddress(z: 14, x: 8800, y: 5701)
    /// The terrain map's land, as its palette has it, and Carto's.
    private static let ownLand = "#F4F3EC"
    private static let cartoLand = "#F2EFE9"
    private let vectorHost = "vector.example.invalid"
    // swiftlint:disable force_unwrapping
    private let rasterURL = URL(string: "https://raster.example.invalid/14/8800/5701.png")!
    private var sources: [String: VectorTileSource] {
        let planet = VectorTileSource(archiveURL: URL(string: "https://\(vectorHost)/planet")!, maximumZ: 15)
        return [Self.light: planet, Self.terrain: planet]
    }
    // swiftlint:enable force_unwrapping

    private static func key(_ providerID: String, _ tile: VectorTileAddress = tile) -> String {
        "\(providerID)/\(tile.z)/\(tile.x)/\(tile.y)"
    }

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

    private func serveLand() {
        let host = vectorHost
        let land = landTile
        StubTileProtocol.respond { url in
            url.host() == host ? .init(data: land) : .tile()
        }
    }

    /// The tile's ground: a hillside in shadow all over.
    private static func hillside(under tile: VectorTileAddress = tile) -> [ElevationSquare: ElevationSquareFile?] {
        ReliefFixture.squares(under: tile, height: ReliefFixture.hillside)
    }

    private func has(_ image: TileImage?, _ hex: String) -> Bool {
        image?.cgImage.map { VectorTileFixture.image($0, has: hex) } ?? false
    }

    @Test("the catalog's terrain map is the OpenHikes map's archive in its own colors, with its relief")
    func catalog() {
        let provider = TileProvider.openHikesTerrain
        #expect(provider.vectorSource == TileProvider.openStreetMap.vectorSource)
        #expect(TileProvider.vectorSources.keys.contains(Self.terrain))
        #expect(TileProvider.vectorPalette(forProviderID: Self.terrain) == .terrain)
        #expect(!VectorTilePalette.terrain.isDark && !VectorTilePalette.terrain.isCarto)
        #expect(TileProvider.relief(forProviderID: Self.terrain) == .light)
        #expect(TileProvider.relief(forProviderID: Self.light) == nil)
        #expect(TileProvider.relief(forProviderID: TileProvider.openHikesDark.id) == nil)
        #expect(TileProvider.relief(forProviderID: "stadia_outdoors") == nil)
        #expect(!provider.fallsBackToRasterTiles, "the raster tiles behind the OpenHikes map are another map's")
        #expect(!provider.requiresPaidAccess && provider.apiKeyPlistKey == nil)
        #expect(!provider.supportsBulkDownload)
        #expect(provider.attribution.credits.contains(.copernicus), "the heights are credited on the map")
        #expect(provider.attribution.compactText == "© OpenStreetMap, ESA WorldCover, Copernicus")
    }

    /// The OpenHikes map with its relief is the third of the OpenHikes
    /// maps, free and keyless as the first is, and its id is a storage
    /// contract as every id in the catalog is. A build from before it
    /// existed reads the id as the default, the same map without its relief.
    @Test("OpenHikes Terrain is the third choice, free and keyless, under a stable id")
    func placement() {
        let provider = TileProvider.openHikesTerrain
        #expect(provider.id == "osm_terrain")
        #expect(TileProvider.all.firstIndex(of: provider) == 2)
        #expect(provider.durableQuota == nil)
        #expect(provider.attribution.credits == TileProvider.openStreetMap.attribution.credits + [.copernicus])
        #expect(provider.maximumZ == TileProvider.openStreetMap.maximumZ)
        #expect(TileProvider.provider(id: "osm_terrain") == provider)
        #expect(TileProvider.renderable(id: "osm_terrain", entitlement: .notEntitled) == provider)
        #expect(TileCache.providerID(forDiskName: "osm_terrain_14_1_2") == provider.id)
        #expect(TileCache.providerID(forDiskName: "osm_14_1_2") == TileProvider.openStreetMap.id)
        // Its template is never asked, and could reach nobody's server but
        // the app's own if it were.
        #expect(provider.urlTemplate.hasPrefix(VectorTileArchives.server.absoluteString))
        #expect(provider.urlTemplate != TileProvider.openHikesDark.urlTemplate)
        let shaded = TileProvider.all.filter { $0.relief != nil }
        #expect(shaded == [provider, .openHikesTerrainDark], "only it and its dark half draw relief")
    }

    @Test("a tile is drawn in the terrain map's colors with its ground's shadow over them, and filed as the tile")
    func tileIsShaded() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.hillside())
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        serveLand()

        let shaded = try #require(await stub.cache.loadTile(forKey: Self.key(Self.terrain), url: rasterURL))
        let plain = try #require(await stub.cache.loadTile(forKey: Self.key(Self.light), url: rasterURL))

        #expect(!has(shaded, Self.ownLand), "no pixel is left the land's own color")
        #expect(!has(shaded, Self.cartoLand))
        let middle = CGRect(x: 200, y: 200, width: 100, height: 100)
        let colors = try #require(shaded.cgImage.map { VectorTileFixture.colors(of: $0, in: middle) })
        #expect(colors.allSatisfy { Self.isDarker($0, than: Self.ownLand) }, "the hillside faces away from the light")
        #expect(has(plain, Self.cartoLand), "and the OpenHikes map is drawn as it always was")
        #expect(stub.isBrowsed(Self.key(Self.terrain)) && stub.isBrowsed(Self.key(Self.light)))
        #expect(!database.requests.isEmpty)
    }

    /// Whether the color `rgb`, as the fixture packs one, is darker in every
    /// channel than `hex`.
    private static func isDarker(_ rgb: Int, than hex: String) -> Bool {
        let other = VectorTileFixture.color(hex)
        return [16, 8, 0].allSatisfy { shift in (rgb >> shift) & 0xFF < (other >> shift) & 0xFF }
    }

    @Test("heights that will not come leave the tile drawn without its relief, and kept in no tier")
    func tileWithoutItsHeightsIsProvisional() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.hillside())
        database.fail(with: URLError(.timedOut))
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        serveLand()

        let flat = try #require(await stub.cache.loadTile(forKey: Self.key(Self.terrain), url: rasterURL))

        #expect(has(flat, Self.ownLand), "the map, in its own colors, without relief")
        #expect(!stub.isBrowsed(Self.key(Self.terrain)), "not filed: it is drawn again once the heights can be had")
        #expect(!stub.isSaved(Self.key(Self.terrain)))
    }

    /// The tile's ground is in two columns of squares, and the eastern one
    /// will not come: the tile is drawn with the relief of the western one,
    /// and still not kept as the tile.
    @Test("a tile short of a square is drawn with the relief of the squares that came, and kept in no tier")
    func tileShortOfASquareKeepsTheRest() async throws {
        let ground = Self.hillside()
        let east = try #require(ground.keys.map(\.column).max())
        #expect(Set(ground.keys.map(\.column)).count > 1, "the tile's ground is in more than one column of squares")
        let (library, database) = ReliefFixture.library(holding: ground)
        for square in ground.keys where square.column == east {
            database.hold(.failed, as: ElevationSquareGrid.recordName(for: square))
        }
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        serveLand()

        let drawn = try #require(await stub.cache.loadTile(forKey: Self.key(Self.terrain), url: rasterURL))
        let image = try #require(drawn.cgImage)
        let west = VectorTileFixture.colors(of: image, in: CGRect(x: 40, y: 200, width: 60, height: 60))

        #expect(west.allSatisfy { Self.isDarker($0, than: Self.ownLand) }, "shaded where its square came")
        #expect(has(drawn, Self.ownLand), "and flat where it did not")
        #expect(!stub.isBrowsed(Self.key(Self.terrain)))
    }

    @Test("a tile too wide to be shaded is the terrain map without relief, filed, and asks for no heights")
    func wideTileIsNotShaded() async throws {
        let (library, database) = ReliefFixture.library()
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        serveLand()
        let wide = VectorTileAddress(z: 10, x: 550, y: 356)

        let flat = try #require(await stub.cache.loadTile(forKey: Self.key(Self.terrain, wide), url: rasterURL))

        #expect(has(flat, Self.ownLand))
        #expect(stub.isBrowsed(Self.key(Self.terrain, wide)))
        #expect(database.requests.isEmpty)
    }

    @Test("a cache with nowhere to read heights draws the terrain map without relief")
    func noHeightsAtAll() async throws {
        let stub = TileSandbox(scripted: true, vectorSources: sources)
        defer { stub.tearDown() }
        serveLand()

        let flat = try #require(await stub.cache.loadTile(forKey: Self.key(Self.terrain), url: rasterURL))

        #expect(has(flat, Self.ownLand))
        #expect(stub.isBrowsed(Self.key(Self.terrain)))
    }

    @Test("the OpenHikes map asks for no heights")
    func lightMapAsksForNone() async throws {
        let (library, database) = ReliefFixture.library(holding: Self.hillside())
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        serveLand()

        _ = try #require(await stub.cache.loadTile(forKey: Self.key(Self.light), url: rasterURL))

        #expect(database.requests.isEmpty)
    }

    /// A square is a hundred kilobytes and nothing stops one once it is
    /// asked for, so the heights are asked for only once there is a basemap
    /// to draw them into: not for a tile the archive has nothing at, and
    /// not while the tile server is failing.
    @Test(
        "a tile the server cannot give draws nothing for the terrain map, and asks for no heights or raster tile",
        arguments: [503, 404, 204]
    )
    func noHeightsForATileThatIsNotDrawn(status: Int) async {
        let (library, database) = ReliefFixture.library(holding: Self.hillside())
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        let host = vectorHost
        StubTileProtocol.respond { url in url.host() == host ? .status(status) : .tile() }

        #expect(await stub.cache.loadTile(forKey: Self.key(Self.terrain), url: rasterURL) == nil)
        #expect(StubTileProtocol.requests.allSatisfy { $0.url?.host() == host })
        #expect(!stub.isBrowsed(Self.key(Self.terrain)))
        // The heights were never begun, so there is no request to wait out.
        #expect(database.requests.isEmpty, "no square was asked for")
    }
}
