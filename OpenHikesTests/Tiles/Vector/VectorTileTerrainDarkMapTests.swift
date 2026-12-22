//
//  VectorTileTerrainDarkMapTests.swift
//  OpenHikesTests
//
//  OpenHikes Terrain Dark: the dark map's drawing with its relief lit for a
//  dark page. What the suite holds is where it stands in the catalog, and
//  what its relief does to the dark ground: a slope away from the light is
//  darker, one facing it lighter, level ground is OpenHikes Dark's own
//  picture, and the lines of equal height are lighter than the ground they
//  cross. What becomes of a tile whose heights will not come is the cache's,
//  and `VectorTileTerrainMapTests` holds it for both maps.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("OpenHikes Terrain Dark's tiles", .serialized)
struct VectorTileTerrainDarkMapTests {
    private static let terrainDark = TileProvider.openHikesTerrainDark.id
    private static let dark = TileProvider.openHikesDark.id
    /// A tile with no mark for a height along one of its lines
    /// (``VectorTileContourFigures``).
    private static let tile = VectorTileAddress(z: 14, x: 8800, y: 5701)
    /// The tile three zooms out that holds it: wide enough to be shaded and
    /// too wide for lines, so its relief is its light and shadow alone.
    private static let wide = VectorTileAddress(z: 11, x: 1100, y: 712)
    /// The dark map's land, as its palette has it.
    private static let land = "#1C1E20"

    private static let earth = VectorTileFixture.Layer(name: "earth", features: [
        .init(
            type: .polygon,
            properties: ["kind": .string("earth")],
            geometry: VectorTileFixture.rectangle(x: 0...VectorTileFixture.grid, y: 0...VectorTileFixture.grid)
        ),
    ])

    /// Ground rising `rise` metres a sample to the south-east, on the grid
    /// `tile` samples its ground on: facing the light where it rises, away
    /// from it where it falls, and level at none.
    private static func ground(rise: Float) -> ReliefHeights {
        let samples = ReliefHeights.side(atZoom: tile.z)
        return ReliefFixture.heights(tile: tile, side: samples, margin: 8, metersPerSample: 6) { column, row in
            1000 + Float(column + row) * rise
        }
    }

    private static func picture(relief: VectorTileRelief?) throws -> CGImage {
        try #require(VectorTileRasterizer.image(
            of: try VectorTileFixture.decoded([earth]),
            from: tile,
            drawing: tile,
            language: "en",
            height: VectorTileFixture.height,
            palette: .dark,
            relief: relief
        ))
    }

    private static let whole = CGRect(
        x: 0,
        y: 0,
        width: VectorTileRasterizer.pixelSize,
        height: VectorTileRasterizer.pixelSize
    )

    /// Whether every channel of `rgb`, as the fixture packs a color, is on
    /// the same side of `hex`'s: lighter, or darker.
    private static func isLighter(_ rgb: Int, than hex: String) -> Bool {
        let other = VectorTileFixture.color(hex)
        return [16, 8, 0].allSatisfy { shift in (rgb >> shift) & 0xFF > (other >> shift) & 0xFF }
    }

    private static func isDarker(_ rgb: Int, than hex: String) -> Bool {
        let other = VectorTileFixture.color(hex)
        return [16, 8, 0].allSatisfy { shift in (rgb >> shift) & 0xFF < (other >> shift) & 0xFF }
    }

    // MARK: The catalog

    @Test("the catalog's dark terrain map is the dark map's drawing of the same archive, with a dark map's relief")
    func catalog() {
        let provider = TileProvider.openHikesTerrainDark
        #expect(provider.vectorSource == TileProvider.openStreetMap.vectorSource)
        #expect(TileProvider.vectorSources.keys.contains(Self.terrainDark))
        #expect(TileProvider.vectorPalette(forProviderID: Self.terrainDark) == .dark)
        #expect(provider.vectorPalette == TileProvider.openHikesDark.vectorPalette, "on level ground, one picture")
        #expect(TileProvider.relief(forProviderID: Self.terrainDark) == .dark)
        #expect(TileProvider.relief(forProviderID: TileProvider.openHikesTerrain.id) == .light)
        #expect(TileProvider.relief(forProviderID: Self.dark) == nil)
        #expect(!provider.fallsBackToRasterTiles, "the raster tiles behind the OpenHikes map are a light map's")
        #expect(!provider.supportsBulkDownload && provider.durableQuota == nil)
        #expect(provider.attribution == TileProvider.openHikesTerrain.attribution, "the heights are credited")
        #expect(provider.attribution.compactText == "© OpenStreetMap, ESA WorldCover, Copernicus")
        #expect(provider.maximumZ == TileProvider.openStreetMap.maximumZ)
    }

    /// Beside the map it is the night's half of, and behind OpenHikes Pro
    /// as the other dark map is: free, it would be the way round that map's
    /// lock. Its id is a storage contract, and the longest of four that
    /// begin alike, so a tile's file is told from OpenHikes Terrain's.
    @Test("OpenHikes Terrain Dark is the fourth choice, behind Pro and keyless, under a stable id")
    func placement() {
        let provider = TileProvider.openHikesTerrainDark
        #expect(provider.id == "osm_terrain_dark")
        #expect(TileProvider.all.firstIndex(of: provider) == 3)
        #expect(TileProvider.all.firstIndex(of: .openHikesTerrain) == 2)
        #expect(provider.requiresPaidAccess && provider.apiKeyPlistKey == nil)
        #expect(TileProvider.provider(id: "osm_terrain_dark") == provider)
        #expect(TileProvider.renderable(id: "osm_terrain_dark", entitlement: .entitled) == provider)
        #expect(TileProvider.renderable(id: "osm_terrain_dark", entitlement: .notEntitled) == .default)
        #expect(TileCache.providerID(forDiskName: "osm_terrain_dark_14_1_2") == provider.id)
        #expect(TileCache.providerID(forDiskName: "osm_terrain_14_1_2") == TileProvider.openHikesTerrain.id)
        #expect(TileCache.providerID(forDiskName: "osm_dark_14_1_2") == TileProvider.openHikesDark.id)
        #expect(TileProvider.fallsBackToRasterTiles(forKey: "osm_terrain_dark/14/1/2") == false)
        // Its template is never asked, and could reach nobody's server but
        // the app's own if it were.
        #expect(provider.urlTemplate.hasPrefix(VectorTileArchives.server.absoluteString))
        let templates = Set(TileProvider.all.filter { $0.vectorSource != nil }.map(\.urlTemplate))
        #expect(templates.count == 4, "each of the four maps names its tile at an address of its own")
    }

    @Test("a tile's relief is drawn as its provider's map draws it")
    func reliefByProvider() throws {
        let heights = Self.ground(rise: 3)
        let night = try #require(VectorTileRasterizer.relief(of: heights, providerID: Self.terrainDark))
        let day = try #require(
            VectorTileRasterizer.relief(of: heights, providerID: TileProvider.openHikesTerrain.id)
        )
        #expect(night.shading == .dark && day.shading == .light)
        #expect(night.contours != nil && day.contours != nil)
        #expect(VectorTileRasterizer.relief(of: heights, providerID: Self.dark) == nil)
    }

    // MARK: On the picture

    @Test("a slope away from the light is darker than the dark map's land, and one facing it lighter")
    func lightAndShadow() throws {
        let shadow = try Self.picture(
            relief: VectorTileRelief(heights: Self.ground(rise: -3), shading: .dark, contours: nil)
        )
        let lit = try Self.picture(
            relief: VectorTileRelief(heights: Self.ground(rise: 3), shading: .dark, contours: nil)
        )
        let middle = CGRect(x: 200, y: 200, width: 100, height: 100)

        let shaded = VectorTileFixture.colors(of: shadow, in: middle)
        let lighted = VectorTileFixture.colors(of: lit, in: middle)
        #expect(!shaded.isEmpty && shaded.allSatisfy { Self.isDarker($0, than: Self.land) })
        #expect(!lighted.isEmpty && lighted.allSatisfy { Self.isLighter($0, than: Self.land) })
        #expect(!VectorTileFixture.image(shadow, has: Self.land) && !VectorTileFixture.image(lit, has: Self.land))
    }

    /// A lit slope takes the light's warmth and no more of it than leaves a
    /// street, the lightest thing laid on the ground, lighter still.
    @Test("a slope squarely in the light is still darker than a street's surface")
    func litGroundStaysUnderAStreet() throws {
        let lit = try Self.picture(
            relief: VectorTileRelief(heights: Self.ground(rise: 6), shading: .dark, contours: nil)
        )
        let street = try #require(VectorTileStyle.road(kind: "minor_road", detail: "residential")).line.color
        let surface = try #require(
            VectorTilePalette.components(of: VectorTilePalette.dark.color(street, as: .surface))
        ).rgb
        let colors = VectorTileFixture.colors(of: lit, in: CGRect(x: 200, y: 200, width: 100, height: 100))

        #expect(colors.allSatisfy { Self.isDarker($0, than: String(format: "#%06X", surface)) })
    }

    @Test("level ground is OpenHikes Dark's own picture")
    func levelGroundIsTheDarkMaps() throws {
        let level = try Self.picture(relief: VectorTileRelief(heights: Self.ground(rise: 0), style: .dark))
        let plain = try Self.picture(relief: nil)

        let (drawn, expected) = (
            VectorTileFixture.colors(of: level, in: Self.whole),
            VectorTileFixture.colors(of: plain, in: Self.whole)
        )
        #expect(drawn == expected, "no tint and no line where nothing rises")
        #expect(VectorTileFixture.image(level, has: Self.land))
    }

    /// The light map's lines are a dark brown on pale ground. Drawn so on
    /// a dark slope they would be lost in its shadow.
    @Test("the lines of equal height are lighter than the ground in shadow they cross")
    func linesAreLighterThanTheirGround() throws {
        let heights = Self.ground(rise: -3)
        let bare = try Self.picture(relief: VectorTileRelief(heights: heights, shading: .dark, contours: nil))
        let lined = try Self.picture(relief: VectorTileRelief(heights: heights, style: .dark))

        let ground = VectorTileFixture.colors(of: bare, in: Self.whole)
        let withLines = VectorTileFixture.colors(of: lined, in: Self.whole)
        #expect(ground.allSatisfy { !Self.isLighter($0, than: Self.land) }, "all of it in shadow")
        #expect(withLines.contains { Self.isLighter($0, than: Self.land) }, "and the lines stand out of it")
    }

    // MARK: Through the cache

    private let vectorHost = "vector.example.invalid"
    // swiftlint:disable force_unwrapping
    private let rasterURL = URL(string: "https://raster.example.invalid/11/1100/712.png")!
    private var sources: [String: VectorTileSource] {
        let planet = VectorTileSource(archiveURL: URL(string: "https://\(vectorHost)/planet")!, maximumZ: 15)
        return [Self.dark: planet, Self.terrainDark: planet]
    }
    // swiftlint:enable force_unwrapping

    private static func key(_ providerID: String) -> String {
        "\(providerID)/\(wide.z)/\(wide.x)/\(wide.y)"
    }

    private func has(_ image: TileImage?, _ hex: String) -> Bool {
        image?.cgImage.map { VectorTileFixture.image($0, has: hex) } ?? false
    }

    /// The responses are `StubTileProtocol`'s, which is process-wide, so
    /// the suite is serialized.
    @Test("a tile is drawn dark with its ground's shadow over it, under a key of its own, and OpenHikes Dark's is not")
    func tileIsShaded() async throws {
        let ground = ReliefFixture.squares(under: Self.wide, height: ReliefFixture.hillside)
        let (library, database) = ReliefFixture.library(holding: ground)
        let stub = TileSandbox(scripted: true, vectorSources: sources, relief: ReliefSquares(library: library))
        defer { stub.tearDown() }
        let host = vectorHost
        let tileBytes = VectorTileFixture.data([Self.earth])
        StubTileProtocol.respond { url in url.host() == host ? .init(data: tileBytes) : .tile() }

        let shaded = try #require(await stub.cache.loadTile(forKey: Self.key(Self.terrainDark), url: rasterURL))
        let asked = database.requests.count
        let plain = try #require(await stub.cache.loadTile(forKey: Self.key(Self.dark), url: rasterURL))

        #expect(!has(shaded, Self.land), "no pixel is left the land's own color")
        let middle = CGRect(x: 200, y: 200, width: 100, height: 100)
        let colors = try #require(shaded.cgImage.map { VectorTileFixture.colors(of: $0, in: middle) })
        #expect(colors.allSatisfy { Self.isDarker($0, than: Self.land) }, "the hillside faces away from the light")
        #expect(has(plain, Self.land), "and OpenHikes Dark is drawn as it always was")
        #expect(stub.isBrowsed(Self.key(Self.terrainDark)) && stub.isBrowsed(Self.key(Self.dark)))
        #expect(asked > 0 && database.requests.count == asked, "only the map with relief asks for heights")
    }
}
