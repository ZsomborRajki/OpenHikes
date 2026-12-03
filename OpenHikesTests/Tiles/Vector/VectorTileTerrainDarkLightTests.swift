//
//  VectorTileTerrainDarkLightTests.swift
//  OpenHikesTests
//
//  What OpenHikes Terrain Dark's light leaves of what is drawn over its
//  ground, measured on drawn tiles: a stream down a lit wood and a street
//  down a lit meadow keep 1.2:1 against the ground beside them on every
//  slope, as level ice and a beach keep it against the water, and a wood
//  the light falls on squarely is still lighter than a level one. The
//  ground turns toward the light down the tile, from nearly level at the
//  top to square at the foot, so one tile holds every slope, and the same
//  tile drawn without the ceiling loses both, which says the slopes reach
//  the light that did.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing

@Suite("OpenHikes Terrain Dark's light")
struct VectorTileTerrainDarkLightTests {
    private static let tile = ReliefFixture.alps
    private static let grid = VectorTileFixture.grid
    /// Where the stream and the street run down the tile, in its pixels,
    /// and where the ground beside them is read.
    private static let line = 128
    private static let beside = 104
    /// The contrast a stream and a street keep against the ground beside
    /// them, as WCAG works it out: 1 for none.
    private static let required = 1.2

    /// Ground facing the north-west all over, flat at the north-west corner
    /// and steeper toward the south-east: from slopes the light barely
    /// touches at the top of the tile to one it falls on squarely at its
    /// foot, the steepest past that.
    private static let ground: ReliefHeights = {
        let side = ReliefHeights.side(atZoom: tile.z)
        let meters: Float = 20
        // Rising as the cube of the way across, so the slope grows from
        // nearly nothing to a little past square down one column.
        let rise = 1.6 * meters / (3 * pow(Float(side + 16), 2) * Float(2).squareRoot() * 1.45)
        return ReliefFixture.heights(tile: tile, side: side, margin: 8, metersPerSample: meters) { column, row in
            1000 + rise * pow(Float(column + row), 3)
        }
    }()

    /// `kind` over the tile but for the stream's bed, as a wood's outline
    /// leaves out the river through it: a wood's trees are drawn over the
    /// water, and would stand in the stream.
    private static func area(_ kind: String) -> VectorTileFixture.Layer {
        let middle = grid * line / VectorTileRasterizer.pixelSize
        return .init(name: "landuse", features: [0...(middle - 64), (middle + 64)...grid].map { columns in
            .init(
                type: .polygon,
                properties: ["kind": .string(kind)],
                geometry: VectorTileFixture.rectangle(x: columns, y: 0...grid)
            )
        })
    }

    /// Down the tile, at ``line``.
    private static var stream: VectorTileFixture.Layer {
        let middle = grid * line / VectorTileRasterizer.pixelSize
        return .init(name: "water", features: [
            .init(
                type: .polygon,
                properties: ["kind": .string("water")],
                geometry: VectorTileFixture.rectangle(x: (middle - 48)...(middle + 48), y: 0...grid)
            ),
        ])
    }

    private static var street: VectorTileFixture.Layer {
        let middle = grid * line / VectorTileRasterizer.pixelSize
        return .init(name: "roads", features: [
            .init(
                type: .line,
                properties: ["kind": .string("major_road"), "kind_detail": .string("tertiary")],
                geometry: VectorTileFixture.line([(middle, 0), (middle, grid)])
            ),
        ])
    }

    private static let earth = VectorTileFixture.Layer(name: "earth", features: [
        .init(
            type: .polygon,
            properties: ["kind": .string("earth")],
            geometry: VectorTileFixture.rectangle(x: 0...grid, y: 0...grid)
        ),
    ])

    /// `layers` drawn on the dark map with ``ground``'s light and shade in
    /// `look`, no lines over it, or level where `look` is `nil`: each
    /// pixel's red, green and blue and a fourth byte, rows down the tile.
    private static func pixels(_ layers: [VectorTileFixture.Layer], look: ReliefShading.Look?) throws -> [UInt8] {
        let image = try #require(VectorTileRasterizer.image(
            of: try VectorTileFixture.decoded([earth] + layers),
            from: tile,
            drawing: tile,
            language: "en",
            height: VectorTileFixture.height,
            palette: .dark,
            relief: look.map { VectorTileRelief(heights: ground, shading: $0, contours: nil) }
        ))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress,
                      width: image.width,
                      height: image.height,
                      bitsPerComponent: 8,
                      bytesPerRow: image.width * 4,
                      space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  )
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(drawn)
        return pixels
    }

    private static func luminance(_ pixels: [UInt8], x: Int, y: Int) -> Double {
        pixels.withUnsafeBytes { ReliefShading.luminance($0, at: (y * VectorTileRasterizer.pixelSize + x) * 4) }
    }

    /// The least contrast down the tile between what runs down ``line`` and
    /// the ground beside it. The ground is the darkest pixel of a few
    /// beside the line: a wood's trees are drawn over it, lighter, and the
    /// edge of one can be any lightness at all, with relief or without.
    private static func leastContrast(_ layers: [VectorTileFixture.Layer], look: ReliefShading.Look) throws -> Double {
        let drawing = try pixels(layers, look: look)
        let ratios = (8..<VectorTileRasterizer.pixelSize - 8).map { y in
            let drawn = luminance(drawing, x: line, y: y)
            let beneath = ground(drawing, y: y)
            return (max(drawn, beneath) + 0.05) / (min(drawn, beneath) + 0.05)
        }
        return ratios.min() ?? 0
    }

    /// The ground's lightness beside ``line`` at `y`: the darkest of a few
    /// pixels, under any tree drawn over them.
    private static func ground(_ pixels: [UInt8], y: Int) -> Double {
        (beside - 8...beside + 8).map { luminance(pixels, x: $0, y: y) }.min() ?? 0
    }

    private static var unbounded: ReliefShading.Look {
        var look = ReliefShading.Look.dark
        look.ceiling = nil
        return look
    }

    @Test("a stream down a lit wood is found on every slope")
    func streamInALitWood() throws {
        let layers = [Self.area("forest"), Self.stream]
        let held = try Self.leastContrast(layers, look: .dark)
        let free = try Self.leastContrast(layers, look: Self.unbounded)
        #expect(held >= Self.required, "\(held)")
        #expect(free < 1.1, "the light alone would lose it: \(free)")
    }

    @Test("a street down a lit meadow is found on every slope")
    func streetOnALitMeadow() throws {
        let layers = [Self.area("grass"), Self.street]
        let held = try Self.leastContrast(layers, look: .dark)
        let free = try Self.leastContrast(layers, look: Self.unbounded)
        #expect(held >= Self.required, "\(held)")
        #expect(free < 1.1, "the light alone would lose it: \(free)")
    }

    /// The ceiling keeps the water and a street apart from the ground, and
    /// leaves a wood the light to show its shape by.
    @Test("a wood the light falls on squarely is still lighter than a level one")
    func woodIsStillLit() throws {
        let lit = try Self.pixels([Self.area("forest")], look: .dark)
        let level = try Self.pixels([Self.area("forest")], look: nil)
        let ceiling = try #require(ReliefShading.Look.dark.ceiling)
        let foot = VectorTileRasterizer.pixelSize - 16
        let bright = Self.ground(lit, y: foot)
        let plain = Self.ground(level, y: foot)
        #expect((bright + 0.05) / (plain + 0.05) >= 1.2, "\(bright) against \(plain)")
        #expect(bright < ceiling)
    }
}
