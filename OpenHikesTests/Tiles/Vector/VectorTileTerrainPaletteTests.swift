//
//  VectorTileTerrainPaletteTests.swift
//  OpenHikesTests
//
//  OpenHikes Terrain's colors: Carto's, with the ground lightened so the
//  relief's light and shadow are what is seen of it. The table is short, and
//  what the suite holds is that it stays what it says: every pair a color the
//  style draws ground in and a paler one for it, and everything that is not
//  ground left exactly as Carto has it.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing

@Suite("OpenHikes Terrain's palette")
struct VectorTileTerrainPaletteTests {
    private static let palette = VectorTilePalette.terrain

    /// How light a color is, as the sum of its channels: enough to tell a
    /// ground color from the paler one that stands for it.
    private static func lightness(_ hex: String) throws -> Int {
        let rgb = try #require(VectorTilePalette.rgb(hex: hex))
        return [VectorTilePalette.redShift, VectorTilePalette.greenShift, 0].reduce(0) { sum, shift in
            sum + Int((rgb >> shift) & VectorTilePalette.channelMask)
        }
    }

    private static func hex(_ color: CGColor) -> String? {
        VectorTilePalette.components(of: color).map { String(format: "#%06X", $0.rgb) }
    }

    @Test(
        "every pair is two colors, the terrain map's the paler",
        arguments: VectorTileTerrainPalette.fills.map(\.carto)
    )
    func pairsLightenTheGround(carto: String) throws {
        let pair = try #require(VectorTileTerrainPalette.fills.first { $0.carto == carto })
        let own = try Self.lightness(pair.own)
        let cartos = try Self.lightness(pair.carto)
        #expect(own > cartos)
        let drawn = Self.palette.color(VectorTileStyle.color(pair.carto), as: .fill)
        #expect(Self.hex(drawn) == pair.own)
        #expect(Self.palette.names(VectorTileStyle.color(pair.carto), as: .fill))
    }

    @Test("no ground color is named twice")
    func pairsAreDistinct() {
        let named = VectorTileTerrainPalette.fills.map(\.carto)
        #expect(Set(named).count == named.count)
    }

    @Test("the ground the map is mostly made of is named: land, wood, meadow, field, rock")
    func commonGroundIsNamed() {
        let ground = [
            VectorTileStyle.land,
            VectorTileStyle.landuseFills["forest"],
            VectorTileStyle.landuseFills["grass"],
            VectorTileStyle.landuseFills["farmland"],
            VectorTileStyle.landuseFills["bare_rock"],
        ]
        for color in ground.compactMap(\.self) {
            let drawn = Self.palette.color(color, as: .fill)
            #expect(Self.hex(drawn) != Self.hex(color), "\(Self.hex(color) ?? "?") is lightened")
        }
        #expect(ground.compactMap(\.self).count == ground.count, "the style still names each of them")
    }

    @Test("what is not ground is Carto's: the water, a road, a name and its halo, an icon")
    func everythingElseIsCartos() {
        let untouched: [(String, VectorTilePalette.Role)] = [
            ("#AAD3DF", .fill), ("#FFFFFF", .surface), ("#BBBBBB", .casing), ("#000000", .text),
            ("#FFFFFF", .halo), ("#734A08", .icon), ("#FA8072", .line),
        ]
        for (color, role) in untouched {
            let drawn = Self.palette.color(VectorTileStyle.color(color), as: role)
            #expect(Self.hex(drawn) == color, "\(color) as \(role)")
        }
    }

    @Test("a ground color is lightened only where it is laid as ground")
    func onlyFillsAreTranslated() {
        let wood = VectorTileStyle.color("#ADD19E")
        #expect(Self.hex(Self.palette.color(wood, as: .fill)) == "#CFE4C3")
        #expect(Self.hex(Self.palette.color(wood, as: .line)) == "#ADD19E")
        #expect(Self.hex(Self.palette.color(wood, as: .pattern)) == "#ADD19E")
    }

    @Test("a see-through color keeps its opacity")
    func opacityIsKept() {
        let wood = VectorTileStyle.color("#ADD19E", alpha: 0.5)
        let drawn = Self.palette.color(wood, as: .fill)
        #expect(Self.hex(drawn) == "#CFE4C3")
        #expect(drawn.alpha == 0.5)
    }

    @Test("it is a light map's palette, and not Carto's own")
    func identity() {
        #expect(!Self.palette.isDark && !Self.palette.isCarto)
        #expect(Self.palette != .carto && Self.palette != .dark)
        #expect(Self.palette.name == "terrain")
    }
}
