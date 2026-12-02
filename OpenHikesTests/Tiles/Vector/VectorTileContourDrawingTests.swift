//
//  VectorTileContourDrawingTests.swift
//  OpenHikesTests
//
//  A whole tile drawn with its relief and the height written along one of
//  its lines. The figure is found by what it changes: two tiles side by
//  side are handed the same ground, and only one of them has a mark, so
//  whatever differs between their pictures is the figure. What covers the
//  ground the figure keeps off is `VectorTileGroundCoverTests`.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Vector tile contour drawing")
struct VectorTileContourDrawingTests {
    private static let grid = VectorTileFixture.grid
    private static let side = VectorTileRasterizer.pixelSize
    /// A tile with a mark, and the one beside it, which has none.
    private static let marked = VectorTileAddress(z: 15, x: 17_782, y: 11_500)
    private static let unmarked = VectorTileAddress(z: 15, x: 17_783, y: 11_500)
    /// A zoom 13 tile with a mark, where only the heavier lines carry
    /// figures, and the one beside it.
    private static let markedAt13 = VectorTileAddress(z: 13, x: 4400, y: 2800)
    private static let unmarkedAt13 = VectorTileAddress(z: 13, x: 4401, y: 2800)

    private static let land = VectorTileFixture.Layer(name: "earth", features: [
        .init(
            type: .polygon,
            properties: ["kind": .string("earth")],
            geometry: VectorTileFixture.rectangle(x: 0...grid, y: 0...grid)
        ),
    ])

    /// A hillside falling three metres a sample southward, on the grid a
    /// tile of `tile`'s zoom samples its ground on.
    private static func hillside(under tile: VectorTileAddress) -> ReliefHeights {
        let samples = ReliefHeights.side(atZoom: tile.z)
        return ReliefFixture.heights(tile: tile, side: samples, margin: 8, metersPerSample: 6) { _, row in
            1000 - Float(row) * 3
        }
    }

    private static func picture(
        of tile: VectorTileAddress,
        layers: [VectorTileFixture.Layer] = [land]
    ) throws -> [UInt8] {
        let image = try #require(VectorTileRasterizer.image(
            of: try VectorTileFixture.decoded(layers),
            from: tile,
            drawing: tile,
            language: "en",
            height: VectorTileFixture.height,
            palette: .terrain,
            relief: VectorTileRelief(heights: hillside(under: tile), style: .light)
        ))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }

    /// The box around every pixel that differs between two pictures, rows
    /// from the top, and how many differ.
    private static func difference(_ one: [UInt8], _ other: [UInt8]) -> (box: CGRect, count: Int) {
        var box = CGRect.null
        var count = 0
        for row in 0..<side {
            for column in 0..<side {
                let index = (row * side + column) * 4
                guard one[index..<index + 3] != other[index..<index + 3] else { continue }
                count += 1
                box = box.union(CGRect(x: column, y: row, width: 1, height: 1))
            }
        }
        return (box, count)
    }

    private static func painter(
        _ layers: [VectorTileFixture.Layer],
        at tile: VectorTileAddress,
        relief: VectorTileRelief? = nil
    ) throws -> VectorTilePainter {
        let decoded = try VectorTileFixture.decoded(layers)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        // Only the relief is drawn into it, and nothing read back.
        let context = try #require(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        return VectorTilePainter(
            context: context,
            tile: decoded,
            details: VectorTileAreaDetails(decoded),
            source: tile,
            target: tile,
            language: "en",
            height: VectorTileFixture.height,
            points: .standard,
            palette: .carto,
            relief: relief
        )
    }

    // MARK: The figure

    @Test("a tile with a mark is drawn with one height along one of its lines, whole inside it")
    func markedTileCarriesItsFigure() throws {
        let with = try Self.picture(of: Self.marked)
        let without = try Self.picture(of: Self.unmarked)

        let figure = Self.difference(with, without)

        // Three digits sixteen pixels high and their halo, and nothing else.
        #expect(figure.count > 100)
        #expect(figure.box.width < 60 && figure.box.height < 40)
        let middle = CGRect(x: 0, y: 0, width: Self.side, height: Self.side).insetBy(dx: 64, dy: 64)
        #expect(middle.contains(figure.box), "about the tile's middle, where its mark is")
        // And the tile with no mark is drawn as a tile with no figures is.
        #expect(try Self.picture(of: Self.unmarked) == without)
    }

    @Test("the figure is where the tile's mark is, on the line that passes nearest it")
    func figureStandsAtTheMark() throws {
        let bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        let mark = try #require(VectorTileContourFigures.mark(of: Self.marked, in: bounds))

        let figure = Self.difference(try Self.picture(of: Self.marked), try Self.picture(of: Self.unmarked))

        // The lines run across, a heavier one every fifty metres: sixteen
        // or seventeen samples, four pixels each.
        #expect(figure.box.midX.isApproximatelyEqual(to: mark.x, absoluteTolerance: 4))
        #expect(figure.box.midY.isApproximatelyEqual(to: mark.y, absoluteTolerance: 40))
    }

    @Test("no height is written below zoom 13, where a tile is a whole valley")
    func noFiguresOnAWideTile() throws {
        let wide = VectorTileAddress(z: 12, x: 2222, y: 1438)
        let beside = VectorTileAddress(z: 12, x: 2223, y: 1438)
        let bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        try #require(VectorTileContourFigures.mark(of: wide, in: bounds) != nil)

        #expect(try Self.picture(of: wide) == Self.picture(of: beside))
    }

    @Test("a road along the line nearest the mark sends the figure to open ground")
    func figureKeepsOffARoad() throws {
        try Self.expectFigureMoves(
            off: ["kind": .string("major_road"), "kind_detail": .string("secondary")],
            on: Self.marked,
            beside: Self.unmarked
        )
    }

    /// Carto draws a bridleway at zoom 13 broken and see-through, and less
    /// than a pixel of the picture wide.
    @Test("so does a bridleway at zoom 13, however faint it is drawn")
    func figureKeepsOffAFaintPath() throws {
        try Self.expectFigureMoves(
            off: ["kind": .string("path"), "kind_detail": .string("bridleway")],
            on: Self.markedAt13,
            beside: Self.unmarkedAt13
        )
    }

    /// Draws `tile` and `beside` with a way of `properties` across them,
    /// right through where `tile`'s figure stands without it, and expects
    /// the figure on another line.
    private static func expectFigureMoves(
        off properties: [String: VectorTileFixture.Value],
        on tile: VectorTileAddress,
        beside: VectorTileAddress,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let mark = try #require(VectorTileContourFigures.mark(of: tile, in: bounds), sourceLocation: sourceLocation)
        let plain = difference(try picture(of: tile), try picture(of: beside))
        try #require(plain.count > 100, "a figure to move", sourceLocation: sourceLocation)
        let row = Int(plain.box.midY) * grid / side
        let way = VectorTileFixture.Layer(name: "roads", features: [
            .init(
                type: .line,
                properties: properties,
                geometry: VectorTileFixture.line([(-grid / 4, row), (grid + grid / 4, row)])
            ),
        ])

        let moved = difference(
            try picture(of: tile, layers: [land, way]),
            try picture(of: beside, layers: [land, way])
        )

        #expect(moved.count > 100, "still written", sourceLocation: sourceLocation)
        #expect(!moved.box.intersects(plain.box), "on another line", sourceLocation: sourceLocation)
        let unit = CGFloat(side) / VectorTileRasterizer.styleTileSize
        let reach = (VectorTileContourFigures.farthest + VectorTileContourFigures.reach) * unit
        #expect(hypot(moved.box.midX - mark.x, moved.box.midY - mark.y) <= reach, sourceLocation: sourceLocation)
    }

    @Test("a reader in feet has the lines counted in feet, and their heights written in feet")
    func figuresInFeet() throws {
        let heights = Self.hillside(under: Self.marked)
        let terrain = TileProvider.openHikesTerrain.id
        let american = try #require(
            VectorTileRasterizer.relief(of: heights, providerID: terrain, locale: Locale(identifier: "en_US"))
        )
        let german = try #require(
            VectorTileRasterizer.relief(of: heights, providerID: terrain, locale: Locale(identifier: "de_DE"))
        )

        let lines = try Self.painter([Self.land], at: Self.marked, relief: american).paintRelief()

        #expect(american.unit == .feet && german.unit == .meters)
        // Zoom 15: the heavier lines alone, every two hundred feet.
        #expect(!lines.isEmpty)
        for line in lines {
            let feet = try #require(Int(line.figure))
            #expect(line.isIndex && feet.isMultiple(of: 200), "\(feet)")
        }
    }
}
