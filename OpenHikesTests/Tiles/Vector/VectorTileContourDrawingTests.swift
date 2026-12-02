//
//  VectorTileContourDrawingTests.swift
//  OpenHikesTests
//
//  A whole tile drawn with its relief and the height written along one of
//  its lines, and the picture of what covers its ground, which the height
//  keeps off. The figure is found by what it changes: two tiles side by
//  side are handed the same ground, and only one of them has a mark, so
//  whatever differs between their pictures is the figure.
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
    private static let street = VectorTileAddress(z: 16, x: 35_200, y: 22_800)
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
        at tile: VectorTileAddress
    ) throws -> VectorTilePainter {
        let decoded = try VectorTileFixture.decoded(layers)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        // Never drawn into: the cover is a picture of its own.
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
            palette: .carto
        )
    }

    /// What covers the ground of `tile`, a street-level one unless said,
    /// drawn from `layers`.
    private static func cover(
        of layers: [VectorTileFixture.Layer],
        at tile: VectorTileAddress = street
    ) throws -> VectorTileGroundCover {
        let painter = try painter(layers, at: tile)
        return try #require(painter.groundCover())
    }

    /// A way through the middle of the tile, from beyond its left edge to
    /// beyond its right: a road unless said.
    private static func way(
        _ properties: [String: VectorTileFixture.Value],
        in layer: String = "roads"
    ) -> VectorTileFixture.Layer {
        .init(name: layer, features: [
            .init(
                type: .line,
                properties: properties,
                geometry: VectorTileFixture.line([(-grid / 4, grid / 2), (grid + grid / 4, grid / 2)])
            ),
        ])
    }

    private static let acrossTheMiddle = CGRect(x: 100, y: CGFloat(side) / 2 - 2, width: 300, height: 4)
    private static let aboveTheMiddle = CGRect(x: 100, y: 40, width: 300, height: 100)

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

    // MARK: What covers the ground

    @Test("a road, a path, a path's bridge and a railway cover the ground they are drawn on")
    func waysCoverTheGround() throws {
        let ways: [[String: VectorTileFixture.Value]] = [
            ["kind": .string("minor_road"), "kind_detail": .string("residential")],
            ["kind": .string("path"), "kind_detail": .string("footway")],
            ["kind": .string("path"), "kind_detail": .string("footway"), "is_bridge": .bool(true)],
            ["kind": .string("rail"), "kind_detail": .string("rail")],
        ]
        for properties in ways {
            let cover = try Self.cover(of: [Self.land, Self.way(properties)])
            #expect(cover.covers(Self.acrossTheMiddle), "\(properties)")
            #expect(!cover.covers(Self.aboveTheMiddle))
        }
    }

    /// The way runs along the edge between two rows of the picture's
    /// pixels, so a line drawn less than a pixel wide covers less than half
    /// of either.
    @Test("a path drawn broken, see-through and less than a pixel wide covers the ground as a solid one")
    func faintPathCoversTheGround() throws {
        let bridleway = Self.way(["kind": .string("path"), "kind_detail": .string("bridleway")])

        let cover = try Self.cover(of: [Self.land, bridleway], at: Self.markedAt13)

        #expect(cover.covers(Self.acrossTheMiddle))
        #expect(!cover.covers(Self.aboveTheMiddle))
    }

    /// A tunnel is drawn faint, as ground with a way under it. A path's
    /// tunnel is drawn with a solid casing all the same, and two tunnels
    /// drawn one over the other are no fainter than a road.
    @Test("no tunnel covers the ground: not a road's, not a path's, and not two drawn one over the other")
    func tunnelsCoverNothing() throws {
        let road = Self.way([
            "kind": .string("minor_road"), "kind_detail": .string("residential"), "is_tunnel": .bool(true),
        ])
        let path = Self.way(["kind": .string("path"), "kind_detail": .string("footway"), "is_tunnel": .bool(true)])
        let twice = VectorTileFixture.Layer(name: "roads", features: road.features + road.features)

        for layer in [road, path, twice] {
            let cover = try Self.cover(of: [Self.land, layer])
            #expect(!cover.covers(Self.acrossTheMiddle))
            #expect(cover.coverage.allSatisfy { $0 == 0 })
        }
    }

    @Test("a cliff, a ridge, a fence, a power line and a border cover the ground they are drawn over")
    func linesOverTheGroundCoverIt() throws {
        let lines = [
            Self.way(["kind": .string("cliff")], in: VectorTileRasterizer.cliffsLayer),
            Self.way(["kind": .string("ridge")], in: VectorTileRasterizer.ridgesLayer),
            Self.way(["kind": .string("fence")], in: "barriers"),
            Self.way(["kind": .string("line")], in: VectorTileRasterizer.powerLayer),
            Self.way(["kind": .string("country")], in: "boundaries"),
        ]

        for line in lines {
            let cover = try Self.cover(of: [Self.land, line])
            #expect(cover.covers(Self.acrossTheMiddle), "\(line.name)")
            #expect(!cover.covers(Self.aboveTheMiddle), "\(line.name)")
        }
    }

    @Test("a tree covers the ground under its crown")
    func treeCoversTheGround() throws {
        let tree = VectorTileFixture.Layer(name: VectorTileRasterizer.treesLayer, features: [
            .init(
                type: .point,
                properties: ["kind": .string("tree")],
                geometry: VectorTileFixture.points([(Self.grid / 2, Self.grid / 2)])
            ),
        ])
        let middle = CGFloat(Self.side) / 2

        let cover = try Self.cover(of: [Self.land, tree])

        #expect(cover.covers(CGRect(x: middle - 1, y: middle - 1, width: 2, height: 2)))
        #expect(!cover.covers(Self.aboveTheMiddle))
    }

    /// A culvert is drawn as a tunnel is, pale, as ground with the stream
    /// under it.
    @Test("a river covers the ground it runs over, and not where it runs through a culvert")
    func culvertCoversNothing() throws {
        let river = Self.way(["kind": .string("river")], in: "water")
        let culvert = VectorTileFixture.Layer(name: VectorTileRasterizer.culvertsLayer, features: [
            .init(
                type: .line,
                properties: ["kind": .string("river")],
                geometry: VectorTileFixture.line([
                    (Self.grid * 3 / 8, Self.grid / 2), (Self.grid * 5 / 8, Self.grid / 2),
                ])
            ),
        ])
        let open = CGRect(x: 40, y: CGFloat(Self.side) / 2 - 2, width: 100, height: 4)
        let piped = CGRect(x: 230, y: CGFloat(Self.side) / 2 - 2, width: 50, height: 4)

        let cover = try Self.cover(of: [Self.land, river, culvert])

        #expect(cover.covers(open))
        #expect(!cover.covers(piped))
        #expect(try Self.cover(of: [Self.land, river]).covers(piped), "where nothing pipes it")
    }

    @Test("water and a building cover the ground, and the ground and what grows on it cover nothing")
    func areasCoverTheGround() throws {
        let half = VectorTileFixture.rectangle(x: 0...Self.grid, y: Self.grid / 2...Self.grid)
        let lake = VectorTileFixture.Layer(name: "water", features: [
            .init(type: .polygon, properties: ["kind": .string("lake")], geometry: half),
        ])
        let house = VectorTileFixture.Layer(name: "buildings", features: [
            .init(type: .polygon, properties: ["kind": .string("building")], geometry: half),
        ])
        let wood = VectorTileFixture.Layer(name: "landuse", features: [
            .init(type: .polygon, properties: ["kind": .string("wood")], geometry: half),
        ])
        let below = CGRect(x: 100, y: 300, width: 300, height: 100)

        for layer in [lake, house] {
            let cover = try Self.cover(of: [Self.land, layer])
            #expect(cover.covers(below), "\(layer.name)")
            #expect(!cover.covers(Self.aboveTheMiddle))
        }
        let open = try Self.cover(of: [Self.land, wood])
        #expect(!open.covers(below) && !open.covers(Self.aboveTheMiddle))
        #expect(open.side == Self.side && open.coverage.count == Self.side * Self.side)
    }
}
