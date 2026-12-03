//
//  VectorTileDarkReadabilityTests.swift
//  OpenHikesTests
//
//  What is read off the dark maps by its lightness against what is beside
//  it, held to figures: the water against the ground a stream crosses and
//  the shore a sea meets, ice against a lake, a clearing against its wood,
//  and the lines of equal height against the ground of a map that draws
//  its relief. Each was measured against the same pair in Carto's colors
//  when the water was made lighter; the figures are WCAG's contrast ratio,
//  1 for none.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing

@Suite("The dark maps' readability")
struct VectorTileDarkReadabilityTests {
    private let dark = VectorTilePalette.dark

    /// A color's relative luminance, as WCAG works it out.
    private func luminance(_ color: CGColor) -> Double {
        guard let rgb = VectorTilePalette.components(of: color)?.rgb else { return .nan }
        let channel = { (shift: UInt32) -> Double in
            let encoded = Double((rgb >> shift) & 0xFF) / 255
            return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private func contrast(_ lhs: CGColor, _ rhs: CGColor) -> Double {
        let (light, dim) = (max(luminance(lhs), luminance(rhs)), min(luminance(lhs), luminance(rhs)))
        return (light + 0.05) / (dim + 0.05)
    }

    private func ground(_ kind: String) throws -> CGColor {
        let fills = VectorTileStyle.landuseFills
        let carto = try #require(fills[kind] ?? VectorTileStyle.landcoverFills[kind], "\(kind)")
        return dark.color(carto, as: .fill)
    }

    private var water: CGColor { dark.color(VectorTileStyle.water, as: .fill) }

    @Test("a stream is found in a wood and in a meadow, and the sea is told from its shore by more than its hue")
    func waterAgainstTheGround() throws {
        let least = [("forest", 1.5), ("grass", 1.25), ("beach", 1.15), ("sand", 1.3)]
        for (kind, ratio) in least {
            let fill = try ground(kind)
            #expect(contrast(water, fill) >= ratio, "\(kind): \(contrast(water, fill))")
        }
        for kind in ["forest", "grass", "beach", "sand", "farmland", "scrub", "residential"] {
            let fill = try ground(kind)
            #expect(luminance(water) > luminance(fill), "\(kind) is darker than the water")
        }
    }

    /// The water is as light as the names on it allow: the palette's own
    /// promise, that no ground outshines a name, is what stops it.
    @Test("the water leaves a place's name 7:1 on it, and its own name and a ferry's line readable")
    func waterUnderWhatIsWrittenOnIt() throws {
        let place = dark.color(VectorTileLabelStyle.look(of: .town).color, as: .text)
        let name = dark.color(VectorTileLabelStyle.look(of: .water).color, as: .text)
        let ferry = try #require(VectorTileStyle.road(kind: "ferry", detail: "")).line.color

        #expect(contrast(place, water) >= 7)
        #expect(contrast(name, water) >= 4)
        #expect(contrast(dark.color(ferry, as: .line), water) >= 3)
    }

    @Test("ice is darker than a lake and lighter than the rock round it, and a path over it is read")
    func iceAgainstWaterAndRock() throws {
        let ice = try ground("glacier")
        let rock = try ground("bare_rock")
        let path = try #require(
            VectorTileStyle.path(VectorTileStyle.PathTraits(kind: .footway, isClosed: false), z: VectorTileStyle.z17)
        )

        #expect(luminance(ice) < luminance(water))
        #expect(contrast(ice, water) >= 1.2)
        #expect(luminance(ice) > luminance(rock))
        #expect(contrast(ice, rock) >= 1.3)
        #expect(contrast(dark.color(path.color, as: .line), ice) >= 3)
    }

    @Test("a clearing is told from the wood round it")
    func meadowAgainstWood() throws {
        let meadow = try ground("grass")
        let wood = try ground("forest")
        #expect(contrast(meadow, wood) >= 1.2)
        #expect(luminance(meadow) < luminance(water), "and no meadow outshines the water")
    }

    /// The relief's light is laid under the water and the streets, and
    /// stops short of both, so each is found on a lit slope as on level
    /// ground (`VectorTileTerrainDarkLightTests` measures it on a tile).
    @Test("the dark relief's light stops 1.2:1 under the water and a street's surface")
    func lightStopsUnderTheWater() throws {
        let ceiling = try #require(ReliefShading.Look.dark.ceiling)
        let street = try #require(VectorTileStyle.road(kind: "major_road", detail: "tertiary")).line.color
        for color in [water, dark.color(street, as: .surface)] {
            let ratio = (luminance(color) + 0.05) / (ceiling + 0.05)
            #expect(ratio >= 1.2, "\(ratio)")
        }
    }

    // MARK: The lines of equal height

    @Test("the lines of equal height and the heights along them have colors of their own, lighter than any ground")
    func reliefLines() {
        let look = ReliefContours.Look.dark
        #expect(dark.names(look.plain.color, as: .line) && dark.names(look.index.color, as: .line))
        #expect(dark.names(VectorTileContourFigures.ink, as: .text))

        let line = dark.color(look.index.color, as: .line)
        let ink = dark.color(VectorTileContourFigures.ink, as: .text)
        let fills = Array(VectorTileStyle.landuseFills.values) + Array(VectorTileStyle.landcoverFills.values)
        for carto in fills + [VectorTileStyle.land] {
            let fill = dark.color(carto, as: .fill)
            #expect(contrast(line, fill) >= 3, "\(String(describing: carto.components))")
            #expect(contrast(ink, fill) >= 4.5, "\(String(describing: carto.components))")
        }
        let halo = dark.color(VectorTileLabelStyle.halo, as: .halo)
        #expect(contrast(ink, halo) >= 7, "a height is cut out of the ground as a name is")
        #expect(luminance(ink) > luminance(line), "a figure is read where a line is only seen")
    }

    /// The light map draws the same lines in the style's own brown, which
    /// its palette leaves as it is.
    @Test("the light terrain map's lines are still the style's dark brown")
    func lightMapsLinesAreUnchanged() throws {
        let rgb = { (color: CGColor) in VectorTilePalette.components(of: color)?.rgb }
        let brown = ReliefContours.Look.light.plain.color
        let ink = VectorTileContourFigures.ink
        let terrain = VectorTilePalette.terrain

        let drawnBrown = try #require(rgb(terrain.color(brown, as: .line)))
        let drawnInk = try #require(rgb(terrain.color(ink, as: .text)))
        #expect(drawnBrown == rgb(brown))
        #expect(drawnInk == rgb(ink))
        #expect(luminance(dark.color(brown, as: .line)) > luminance(brown))
    }
}
