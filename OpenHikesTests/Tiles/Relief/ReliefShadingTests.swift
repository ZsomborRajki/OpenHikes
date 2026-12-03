//
//  ReliefShadingTests.swift
//  OpenHikesTests
//
//  The light and shadow a tile's ground is drawn with. What the suite holds
//  is what the map is read by: level ground is left as it was drawn, a slope
//  facing the north-west is lighter and one facing away darker, more so the
//  steeper, and never so dark that what is drawn on it is lost.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Relief shading")
struct ReliefShadingTests {
    private static let look = ReliefShading.Look.light

    /// Ground rising `east` metres a sample eastward and `south` southward.
    private static func slope(east: Float = 0, south: Float = 0) -> ReliefHeights {
        ReliefFixture.heights { column, row in 1000 + Float(column) * east + Float(row) * south }
    }

    /// The middle sample's pixel: red, green, blue and opacity, 0 to 255,
    /// the colors multiplied by the opacity as the picture holds them.
    private static func middlePixel(of heights: ReliefHeights, look: ReliefShading.Look = look) throws -> [UInt8] {
        let picture = try #require(ReliefShading.picture(of: heights, look: look))
        #expect(picture.width == heights.width && picture.height == heights.width)
        let data = try #require(picture.dataProvider?.data as Data?)
        let offset = (heights.width / 2 * heights.width + heights.width / 2) * 4
        return Array(data[offset..<offset + 4])
    }

    private static func middle(of heights: ReliefHeights) -> (shade: Float, steep: Float) {
        ReliefShading.light(of: heights, look: look)[heights.width / 2 * heights.width + heights.width / 2]
    }

    @Test("level ground takes no tint at all")
    func levelGroundIsUntouched() throws {
        let level = ReliefFixture.heights { _, _ in 640 }
        let picture = try #require(ReliefShading.picture(of: level, look: Self.look))
        let data = try #require(picture.dataProvider?.data as Data?)

        #expect(data.allSatisfy { $0 == 0 }, "see-through everywhere")
        #expect(Self.middle(of: level).shade == 0)
        #expect(Self.middle(of: level).steep == 0)
    }

    @Test("a slope facing the north-west is lit, and one facing the south-east is in shadow")
    func lightComesFromTheNorthWest() throws {
        // Rising to the south-east, the ground faces the north-west.
        let lit = Self.slope(east: 8, south: 8)
        let shaded = Self.slope(east: -8, south: -8)

        #expect(Self.middle(of: lit).shade > 0.3)
        #expect(Self.middle(of: shaded).shade < -0.3)

        let light = try Self.middlePixel(of: lit)
        let shadow = try Self.middlePixel(of: shaded)
        #expect(light[3] > 40 && shadow[3] > 40, "both are laid on")
        #expect(light[0] > 200 * Int(light[3]) / 255, "the light is nearly white")
        #expect(Int(shadow[0]) < 60 * Int(shadow[3]) / 255, "the shadow is dark")
    }

    @Test("a slope across the light is neither")
    func slopeAcrossTheLight() {
        // Facing the south-west: as far from the light as level ground is,
        // less what its tilt takes off.
        let across = Self.middle(of: Self.slope(east: 8, south: -8))
        #expect(across.shade < 0 && across.shade > -0.35)
    }

    @Test("the steeper a slope away from the light, the darker, up to the look's own limit")
    func shadowDeepensToALimit() throws {
        let rises: [Float] = [1, 3, 8, 20, 80]
        let opacities = try rises.map { rise in
            try Self.middlePixel(of: Self.slope(east: -rise, south: -rise))[3]
        }
        #expect(opacities == opacities.sorted(), "never lighter for being steeper")
        #expect(opacities[0] < opacities[2] && opacities[2] < opacities[4])
        let limit = (Self.look.shadow.strength + Self.look.steepness) * 255
        #expect(Double(opacities[4]) <= limit + 1, "a wall is no darker than the look allows")
        #expect(Self.look.shadow.strength <= 0.4, "and a name on it still reads")
    }

    /// A dark page's ground is nearly black: a shadow has little to take
    /// from it and a light much to add, so the light is laid thin.
    @Test("the dark map's look lights and shades the same slopes, its light warm and laid thinner")
    func darkLook() throws {
        let dark = ReliefShading.Look.dark
        let light = try Self.middlePixel(of: Self.slope(east: 8, south: 8), look: dark)
        let shadow = try Self.middlePixel(of: Self.slope(east: -8, south: -8), look: dark)
        let lightMaps = try Self.middlePixel(of: Self.slope(east: 8, south: 8))

        #expect(light[3] > 10 && shadow[3] > 40, "both are laid on")
        #expect(light[3] < lightMaps[3], "the light thinner than the light map's")
        #expect(light[0] > light[2], "and warm")
        #expect(Int(shadow[0]) < 20 * Int(shadow[3]) / 255, "the shadow is nearly black")
        #expect(dark.shadow.strength <= Self.look.shadow.strength, "and no stronger than the light map's")
        #expect(dark.light.strength < 0.25, "a lit slope stays darker than a street that crosses it")
        #expect(dark.azimuth == Self.look.azimuth && dark.exaggeration == Self.look.exaggeration)
        #expect(dark.knee == Self.look.knee && dark.broadShare == Self.look.broadShare, "the same light")
    }

    /// One pixel of each case a picture under a ceiling meets, a row of
    /// four with a fifth, unused byte of padding at the end of the row.
    @Test("a light under a ceiling keeps a little lift whole, eases a lot under it, and leaves shadow alone")
    func lightUnderACeiling() {
        let ceiling = 0.055
        let ground: [UInt8] = [
            27, 52, 35, 255, // a wood, lifted a little
            27, 52, 35, 255, // a wood, lifted a lot
            90, 90, 90, 255, // ground already past the ceiling, lifted
            44, 67, 40, 255, // a meadow, darkened
            7,
        ]
        let lit: [UInt8] = [
            31, 56, 38, 255,
            68, 87, 67, 255,
            120, 118, 112, 255,
            30, 45, 28, 255,
            7,
        ]
        var held = lit
        held.withUnsafeMutableBytes { held in
            ground.withUnsafeBytes { ground in
                ReliefShading.holdLight(held, over: ground, width: 4, height: 1, bytesPerRow: 17, below: ceiling)
            }
        }
        let luminance = { (pixels: [UInt8], pixel: Int) in
            pixels.withUnsafeBytes { ReliefShading.luminance($0, at: pixel * 4) }
        }

        let little = (luminance(held, 0) - luminance(ground, 0)) / (luminance(lit, 0) - luminance(ground, 0))
        #expect(little > 0.85, "a little light far under the ceiling is kept nearly whole")
        #expect(luminance(held, 1) < ceiling && luminance(held, 1) > luminance(ground, 1), "a lot is eased under it")
        #expect(luminance(lit, 1) > ceiling, "precondition: the light would have passed it")
        for channel in 4..<7 {
            #expect(held[channel] >= ground[channel] && held[channel] <= lit[channel], "toward the light's own color")
        }
        #expect(Array(held[8..<12]) == Array(ground[8..<12]), "ground already past it takes none")
        #expect(Array(held[12..<17]) == Array(lit[12..<17]), "and a shadow, and what is past a row, are left")
        #expect(ReliefShading.Look.light.ceiling == nil, "the light map's light has no ceiling")
    }

    @Test("the light is kept whole up to half the room under the ceiling, and eased into the rest of it")
    func easing() {
        let room = 0.02
        #expect(ReliefShading.eased(0.004, into: room) == 0.004)
        #expect(ReliefShading.eased(0.01, into: room) == 0.01)
        let more = ReliefShading.eased(0.015, into: room)
        let most = ReliefShading.eased(1, into: room)
        #expect(more > 0.01 && more < 0.015)
        #expect(most > more && most <= room)
        #expect(ReliefShading.eased(0.01, into: 0) == 0 && ReliefShading.eased(0.01, into: -0.01) == 0, "no room")
    }

    @Test("a gentle slope is shaded more than in proportion, so low hills still stand out")
    func gentleSlopesStandOut() throws {
        let gentle = try Self.middlePixel(of: Self.slope(east: -3, south: -3))[3]
        var proportional = Self.look
        proportional.knee = 0
        let plain = try Self.middlePixel(of: Self.slope(east: -3, south: -3), look: proportional)[3]
        #expect(gentle > plain)
    }

    @Test("the ground is lit as steeper than it is, more the wider the tile")
    func exaggerationByZoom() {
        let light = Self.look
        #expect(light.exaggeration(atZoom: 11) > light.exaggeration(atZoom: 13))
        #expect(light.exaggeration(atZoom: 13) > light.exaggeration(atZoom: 15))
        #expect(light.exaggeration(atZoom: 15) == light.exaggeration(atZoom: 19), "the last figure stands")
        #expect(light.exaggeration(atZoom: 5) == light.exaggeration(atZoom: 11))
        #expect(light.exaggeration(atZoom: 19) >= 1)
    }

    @Test("ground with no height takes no tint, and neither do the samples that would read a slope off it")
    func unknownGroundIsUntouched() throws {
        let heights = ReliefFixture.heights { column, row in
            column == 20 && row == 20 ? .nan : 1000 + Float(column) * 8
        }
        let light = ReliefShading.light(of: heights, look: Self.look)
        let width = heights.width
        #expect(light[20 * width + 20].shade.isNaN)
        #expect(light[20 * width + 21].shade.isNaN && light[21 * width + 20].shade.isNaN)
        #expect(!light[25 * width + 25].shade.isNaN)

        let picture = try #require(ReliefShading.picture(of: heights, look: Self.look))
        let data = try #require(picture.dataProvider?.data as Data?)
        #expect(data[(20 * width + 20) * 4 + 3] == 0)
    }

    @Test("the outermost samples, which have no neighbor to read a slope from, are left see-through")
    func outermostSamples() {
        let heights = Self.slope(east: 8)
        let light = ReliefShading.light(of: heights, look: Self.look)
        let width = heights.width
        #expect(light[0].shade.isNaN && light[width - 1].shade.isNaN && light[width * width - 1].shade.isNaN)
        #expect(!light[width + 1].shade.isNaN)
    }

    @Test("two tiles side by side are lit alike where they meet")
    func neighborsAgreeAcrossTheirEdge() throws {
        let rugged: (Double, Double) -> Double = { latitude, longitude in
            1500 + 600 * sin(latitude * 900) * cos(longitude * 700)
        }
        let west = ReliefFixture.alps
        let east = VectorTileAddress(z: west.z, x: west.x + 1, y: west.y)
        let left = try #require(ReliefHeights(tile: west, squares: ReliefFixture.squares(under: west, height: rugged)))
        let right = try #require(ReliefHeights(tile: east, squares: ReliefFixture.squares(under: east, height: rugged)))
        let mine = ReliefShading.light(of: left, look: Self.look)
        let theirs = ReliefShading.light(of: right, look: Self.look)

        for offset in -2...1 {
            for row in stride(from: left.margin, to: left.margin + left.side, by: 16) {
                let here = mine[row * left.width + left.margin + left.side + offset].shade
                let there = theirs[row * right.width + right.margin + offset].shade
                #expect(here.isApproximatelyEqual(to: there, absoluteTolerance: 0.001), "row \(row), \(offset)")
            }
        }
    }
}
