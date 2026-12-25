//
//  VectorTileRoadWidthsTests.swift
//  OpenHikesTests
//
//  How wide each road is drawn, held to OpenStreetMap Carto's `roads.mss`
//  (v6.1.0) class by class and zoom by zoom: the whole width with its casing,
//  and the casing's side on the ground and on a bridge. All in the pixels of a
//  256-pixel tile, which a drawn tile has two of for each.
//

import CoreGraphics
@testable import OpenHikes
import RealModule
import Testing

@Suite("Vector tile road widths")
struct VectorTileRoadWidthsTests {
    /// Carto's figures for a class of road, one a zoom and the last for
    /// ``deepestZ``: before a list's first zoom there is none.
    nonisolated struct Row: Sendable, CustomTestStringConvertible {
        /// Its kind, its detail and its service, as the archives file it.
        let road: String
        let widths: [CGFloat]
        let casing: [CGFloat]
        let bridgeCasing: [CGFloat]

        var testDescription: String { road }

        func style() throws -> VectorTileStyle.Road {
            let tags = road.split(separator: "/").map(String.init)
            return try #require(VectorTileStyle.road(kind: tags[0], detail: tags[1], service: tags.dropFirst(2).first))
        }
    }

    private static let deepestZ = 19

    nonisolated private static let majorCasing: [CGFloat] = [0.5, 0.5, 0.5, 0.7, 0.7, 1, 1, 1]
    nonisolated private static let majorBridge: [CGFloat] = [0.5, 0.5, 0.5, 0.75, 0.75, 1, 1, 1]
    nonisolated private static let linkCasing: [CGFloat] = [0.3, 0.5, 0.5, 0.6, 0.6, 0.8, 0.8, 0.8]
    nonisolated private static let minorBridge: [CGFloat] = [0.1, 0.5, 0.5, 0.75, 0.75, 0.8, 0.8, 0.8]
    nonisolated private static let streetCasing: [CGFloat] = [0.5, 0.55, 0.6, 0.6, 0.8, 0.8, 0.8]
    nonisolated private static let streetBridge: [CGFloat] = [0.5, 0.5, 0.75, 0.75, 0.8, 0.8, 0.8]

    nonisolated static let mainRoads = [
        Row(
            road: "highway/motorway",
            widths: [0.4, 0.8, 1, 1.4, 1.9, 2, 3.5, 6, 6, 10, 10, 18, 21, 27],
            casing: majorCasing,
            bridgeCasing: majorBridge
        ),
        Row(
            road: "major_road/trunk",
            widths: [0.4, 0.6, 1, 1.4, 1.9, 1.9, 3.5, 6, 6, 10, 10, 18, 21, 27],
            casing: majorCasing,
            bridgeCasing: majorBridge
        ),
        Row(
            road: "major_road/primary",
            widths: [1, 1.4, 1.8, 1.8, 3.5, 5, 5, 10, 10, 18, 21, 27],
            casing: majorCasing,
            bridgeCasing: majorBridge
        ),
        Row(
            road: "major_road/secondary",
            widths: [1, 1.1, 1.1, 3.5, 5, 5, 9, 10, 18, 21, 27],
            casing: [0.3, 0.35, 0.35, 0.7, 0.7, 1, 1, 1],
            bridgeCasing: [0.1, 0.5, 0.6, 0.75, 0.75, 1, 1, 1]
        ),
        Row(
            road: "major_road/tertiary",
            widths: [0.7, 0.7, 2.5, 4, 5, 9, 10, 18, 21, 27],
            casing: [0.3, 0.5, 0.55, 0.6, 0.6, 0.8, 0.8, 0.8],
            bridgeCasing: minorBridge
        ),
    ]

    /// In the order of ``mainRoads``.
    nonisolated static let links = [
        Row(
            road: "highway/motorway_link",
            widths: [1.9, 2, 1.5, 4, 4, 7.8, 7.8, 12, 13, 16],
            casing: linkCasing,
            bridgeCasing: minorBridge
        ),
        Row(
            road: "major_road/trunk_link",
            widths: [1.9, 1.9, 1.5, 4, 4, 7.8, 7.8, 12, 13, 16],
            casing: linkCasing,
            bridgeCasing: minorBridge
        ),
        Row(
            road: "major_road/primary_link",
            widths: [1.8, 1.8, 1.5, 4, 4, 7.8, 7.8, 12, 13, 16],
            casing: linkCasing,
            bridgeCasing: minorBridge
        ),
        Row(
            road: "major_road/secondary_link",
            widths: [1.1, 1.1, 1.5, 4, 4, 7, 7, 12, 13, 16],
            casing: linkCasing,
            bridgeCasing: minorBridge
        ),
        Row(
            road: "major_road/tertiary_link",
            widths: [0.7, 0.7, 1.5, 3, 3, 7, 7, 12, 13, 16],
            casing: linkCasing,
            bridgeCasing: minorBridge
        ),
    ]

    nonisolated static let streets = [
        Row(
            road: "minor_road/residential",
            widths: [0.5, 2.5, 3, 5, 6, 12, 13, 17],
            casing: streetCasing,
            bridgeCasing: streetBridge
        ),
        Row(
            road: "minor_road/unclassified",
            widths: [0.8, 2.5, 3, 5, 6, 12, 13, 17],
            casing: streetCasing,
            bridgeCasing: streetBridge
        ),
        Row(
            road: "other/living_street",
            widths: [2, 3, 5, 6, 12, 13, 17],
            casing: streetCasing,
            bridgeCasing: streetBridge
        ),
        Row(
            road: "path/pedestrian",
            widths: [3, 5, 6, 12, 13, 17],
            casing: [0.55, 0.6, 0.6, 0.8, 0.8, 0.8],
            bridgeCasing: [0.5, 0.75, 0.75, 0.8, 0.8, 0.8]
        ),
        Row(
            road: "minor_road/service",
            widths: [2, 2, 3.5, 7, 8.5, 11],
            casing: [0.55, 0.55, 0.6, 0.8, 0.8, 0.8],
            bridgeCasing: [0.5, 0.5, 0.75, 0.8, 0.8, 0.8]
        ),
        Row(
            road: "minor_road/road",
            widths: [1, 1, 1, 1, 2, 2, 3.5, 7, 8.5, 11],
            casing: [0.55, 0.55, 0.6, 0.8, 0.8, 0.8],
            bridgeCasing: [0.5, 0.5, 0.75, 0.8, 0.8, 0.8]
        ),
    ] + ["driveway", "parking_aisle", "drive-through"].map { service in
        Row(
            road: "minor_road/service/\(service)",
            widths: [2, 3.5, 4.75, 5.5],
            casing: [0.6, 0.8, 0.8, 0.8],
            bridgeCasing: [0.75, 0.8, 0.8, 0.8]
        )
    }

    @Test("each class of road has Carto's width and casing at every zoom", arguments: mainRoads + links + streets)
    func figures(row: Row) throws {
        let road = try row.style()
        for z in 0...Self.deepestZ {
            let line = road.line(at: z)
            let side = line.width.value(at: z) > 0 ? line.casing?.side : nil
            let drawn = [line.width, side?.ground, side?.bridge].map { $0?.value(at: z) ?? 0 }
            let carto = [row.widths, row.casing, row.bridgeCasing].map { figures in
                let index = z - (Self.deepestZ + 1 - figures.count)
                return index < 0 ? 0 : figures[index]
            }
            for (own, theirs) in zip(drawn, carto) {
                #expect(own.isApproximatelyEqual(to: theirs, absoluteTolerance: 0.001), "\(drawn), \(carto) at \(z)")
            }
        }
    }

    @Test("a link is narrower than its road from zoom 12", arguments: zip(mainRoads, links))
    func linksAreNarrower(road: Row, link: Row) throws {
        let main = try road.style().line
        let slip = try link.style().line
        for z in 12...Self.deepestZ {
            #expect(slip.width.value(at: z) < main.width.value(at: z), "at \(z)")
        }
        #expect(slip.color == main.color)
        #expect(slip.casing?.color == main.casing?.color)
    }

    @Test("a street, and a secondary or a tertiary road and its links, are a gray line until they have a casing")
    func farRoadsAreGray() throws {
        let gray = VectorTileStyle.color("#BBBBBB")
        let far = [
            (kind: "minor_road", detail: "residential", last: 12), ("minor_road", "unclassified", 12),
            ("minor_road", "road", 13), ("major_road", "secondary", 11), ("major_road", "secondary_link", 11),
            ("major_road", "tertiary", 11), ("major_road", "tertiary_link", 11),
        ]
        for (kind, detail, last) in far {
            let road = try #require(VectorTileStyle.road(kind: kind, detail: detail))
            #expect(road.line(at: last).color == gray, "\(detail)")
            #expect(road.line(at: last).casing == nil, "\(detail)")
            #expect(road.line(at: last + 1).casing != nil, "\(detail)")
        }
    }

    // MARK: Drawn

    private static let grid = VectorTileFixture.grid

    /// The middle column of a tile at `z` crossed from side to side by one
    /// road, from the top down, a pixel as its red, green and blue.
    private static func column(
        in layer: String,
        _ properties: [String: VectorTileFixture.Value],
        z: Int
    ) throws -> [[Int]] {
        let road = VectorTileFixture.Layer(name: layer, features: [
            .init(
                type: .line,
                properties: properties,
                geometry: VectorTileFixture.line([(-grid / 4, grid / 2), (grid + grid / 4, grid / 2)])
            ),
        ])
        let tile = VectorTileAddress(z: z, x: 1 << (z - 1), y: 1 << (z - 1))
        let image = try VectorTileFixture.image([VectorTileFixture.land, road], from: tile)
        let pixels = try VectorTileFixture.rgba(of: image)
        return (0..<image.height).map { row in
            let start = (row * image.width + image.width / 2) * 4
            return pixels[start..<(start + 3)].map(Int.init)
        }
    }

    /// The rows of a ``column(in:_:z:)`` its road is drawn on.
    private static func drawn(_ column: [[Int]]) -> [Int] {
        column.indices.filter { column[$0] != column[0] }
    }

    /// At zoom 16 a driveway is two pixels wide in all, so four of the
    /// picture's, the outer two its casing.
    @Test("a driveway is drawn as wide as Carto's, with its casing inside that width")
    func drivewayHoldsItsCasing() throws {
        let layer = VectorTileRasterizer.serviceRoadsLayer
        let column = try Self.column(in: layer, ["service": .string("driveway")], z: 16)
        let middle = column.count / 2

        #expect(Self.drawn(column) == Array((middle - 2)..<(middle + 2)))
        for row in [middle - 2, middle + 1] {
            #expect(column[row].allSatisfy { abs($0 - 0xBB) <= 3 }, "the casing, \(column[row])")
        }
        for row in [middle - 1, middle] {
            #expect(column[row].allSatisfy { $0 > 0xE0 }, "the road between its sides, \(column[row])")
        }
    }

    @Test("a road in a tunnel, which is given no casing, is as wide as one with its casing")
    func tunnelsKeepTheWholeWidth() throws {
        let layer = VectorTileRasterizer.serviceRoadsLayer
        let driveway: [String: VectorTileFixture.Value] = ["service": .string("driveway")]
        let ground = try Self.column(in: layer, driveway, z: 16)
        let tunnel = try Self.column(in: layer, driveway.merging(["is_tunnel": .bool(true)]) { $1 }, z: 16)
        let rows = Self.drawn(tunnel)

        #expect(rows.count == 4)
        #expect(rows == Self.drawn(ground))
        #expect(Set(rows.map { tunnel[$0] }).count == 1, "one color, with no casing at its sides")
    }

    /// At zoom 14 a side of a secondary road's casing is 0.7 of the picture's
    /// pixels on the ground and 1.2 on a bridge, in the same five of a tile's.
    @Test("a bridge is as wide as its road, with a bridge's casing")
    func bridgesHaveTheirOwnCasing() throws {
        let secondary: [String: VectorTileFixture.Value] = [
            "kind": .string("major_road"), "kind_detail": .string("secondary"),
        ]
        let ground = try Self.column(in: "roads", secondary, z: 14)
        let bridge = try Self.column(in: "roads", secondary.merging(["is_bridge": .bool(true)]) { $1 }, z: 14)
        let outer = try #require(Self.drawn(ground).first)

        #expect(Self.drawn(ground).count == 10)
        #expect(Self.drawn(bridge) == Self.drawn(ground))
        #expect(zip(bridge[outer], [0x70, 0x7D, 0x05]).allSatisfy { abs($0 - $1) <= 3 }, "\(bridge[outer])")
        #expect(zip(ground[outer], bridge[outer]).allSatisfy { $0 > $1 + 20 }, "\(ground[outer])")
    }
}
