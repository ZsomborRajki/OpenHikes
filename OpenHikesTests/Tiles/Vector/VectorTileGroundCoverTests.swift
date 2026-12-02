//
//  VectorTileGroundCoverTests.swift
//  OpenHikesTests
//
//  What covers a drawn tile's ground, which a height written along a line
//  of the relief keeps off (``VectorTileGroundCover``): the water, the
//  buildings, the ways drawn solid at their width, and every line and mark
//  drawn over the ground, and no tunnel and no area. Each case draws a
//  tile's cover from a few features and reads it.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing

@Suite("Vector tile ground cover")
struct VectorTileGroundCoverTests {
    private static let grid = VectorTileFixture.grid
    private static let side = VectorTileRasterizer.pixelSize
    private static let street = VectorTileAddress(z: 16, x: 35_200, y: 22_800)
    /// A tile at zoom 13, where a bridleway is drawn faintest.
    private static let zoom13 = VectorTileAddress(z: 13, x: 4400, y: 2800)

    private static let land = VectorTileFixture.Layer(name: "earth", features: [
        .init(
            type: .polygon,
            properties: ["kind": .string("earth")],
            geometry: VectorTileFixture.rectangle(x: 0...grid, y: 0...grid)
        ),
    ])

    /// What covers the ground of `tile`, a street-level one unless said,
    /// drawn from `layers`.
    private static func cover(
        of layers: [VectorTileFixture.Layer],
        at tile: VectorTileAddress = street
    ) throws -> VectorTileGroundCover {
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
        let painter = VectorTilePainter(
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

        let cover = try Self.cover(of: [Self.land, bridleway], at: Self.zoom13)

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

    @Test("ground is covered wherever any of a pixel is, and nowhere beyond the picture")
    func coverReadsItsPixels() {
        let pixels = VectorTileRasterizer.pixelSize
        var coverage = [UInt8](repeating: 0, count: pixels * pixels)
        coverage[10 * pixels + 20] = 200
        coverage[30 * pixels + 40] = 1
        let cover = VectorTileGroundCover(side: pixels, coverage: coverage)

        #expect(cover.covers(CGRect(x: 18, y: 8, width: 4, height: 4)))
        #expect(cover.covers(CGRect(x: 20.2, y: 10.2, width: 0.5, height: 0.5)), "any part of a covered pixel")
        #expect(!cover.covers(CGRect(x: 21, y: 8, width: 4, height: 4)))
        #expect(cover.covers(CGRect(x: 38, y: 28, width: 4, height: 4)), "the edge of a path less than a pixel wide")
        #expect(!cover.covers(CGRect(x: 41, y: 31, width: 4, height: 4)))
        #expect(!cover.covers(CGRect(x: -50, y: -50, width: 40, height: 40)))
        #expect(!cover.covers(CGRect(x: CGFloat(pixels) + 5, y: 5, width: 40, height: 40)))
        #expect(cover.covers(CGRect(x: -50, y: -50, width: 80, height: 80)), "cut to the picture, and read")
    }
}
