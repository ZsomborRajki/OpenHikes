//
//  VectorTileDrawingTests.swift
//  OpenHikesTests
//
//  What tells the colors a build draws the vector maps in from another
//  build's: the same for the same colors, whatever order they are listed
//  in, and another for one color changed, in a palette or in a relief's
//  light. `VectorTileArchivesTests` holds what a launch does with it.
//

@testable import OpenHikes
import Testing

@Suite("Vector tile drawing")
struct VectorTileDrawingTests {
    private typealias Map = VectorTileDrawing.Map

    private static func palette(_ pairs: [(carto: String, own: String)]) -> VectorTilePalette {
        VectorTilePalette(name: "dark", isDark: true, shared: pairs) { rgb, _ in rgb }
    }

    private static func map(_ id: String, _ palette: VectorTilePalette, _ shading: ReliefShading.Look? = nil) -> Map {
        Map(providerID: id, palette: palette, shading: shading)
    }

    @Test("the same colors are the same drawing, whatever order they are listed in")
    func sameColors() {
        let pairs: [(carto: String, own: String)] = [("#AAD3DF", "#215275"), ("#ADD19E", "#1B3423")]
        let listed = Self.palette(pairs)
        let reversed = Self.palette(Array(pairs.reversed()))

        let one = VectorTileDrawing.fingerprint(of: [Self.map("a", listed), Self.map("b", .carto, .light)])
        let other = VectorTileDrawing.fingerprint(of: [Self.map("b", .carto, .light), Self.map("a", reversed)])
        #expect(one == other)
        #expect(one.count == 64, "a SHA-256 in hex")
    }

    /// OpenHikes Dark's water before it was lightened.
    @Test("one color changed is another drawing, in a palette or in a relief's light")
    func oneColorChanged() {
        let water = Self.palette([("#AAD3DF", "#215275")])
        let olderWater = Self.palette([("#AAD3DF", "#1E4866")])
        let drawing = VectorTileDrawing.fingerprint(of: [Self.map("osm_dark", water)])
        #expect(drawing != VectorTileDrawing.fingerprint(of: [Self.map("osm_dark", olderWater)]))

        var unbounded = ReliefShading.Look.dark
        unbounded.ceiling = nil
        let lit = VectorTileDrawing.fingerprint(of: [Self.map("osm_terrain_dark", water, .dark)])
        #expect(lit != VectorTileDrawing.fingerprint(of: [Self.map("osm_terrain_dark", water, unbounded)]))
        #expect(lit != drawing, "and a map with relief is not one without")
    }

    @Test("this build's drawing is every vector map's, each in its own palette and light")
    func currentCoversTheCatalog() {
        let maps = TileProvider.all.filter { $0.vectorSource != nil }.map { provider in
            Self.map(provider.id, provider.vectorPalette, provider.relief?.shading)
        }
        #expect(maps.count == 4)
        #expect(VectorTileDrawing.current == VectorTileDrawing.fingerprint(of: maps))
        #expect(VectorTileDrawing.current != VectorTileDrawing.fingerprint(of: Array(maps.dropLast())))
    }
}
