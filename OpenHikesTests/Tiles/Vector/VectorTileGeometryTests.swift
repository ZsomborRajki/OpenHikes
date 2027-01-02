//
//  VectorTileGeometryTests.swift
//  OpenHikesTests
//
//  How far a feature's commands are followed: every point the archives cut a
//  tile's features at is kept, and none that no archive could hold.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing

@Suite("Vector tile geometry")
struct VectorTileGeometryTests {
    private static let tile = VectorTileAddress(z: 15, x: 17_600, y: 11_400)
    private static let grid = VectorTileFixture.grid
    /// A point no tile's grid holds, as near as a tile's numbers reach.
    nonisolated private static let farAway = 1 << 30

    private func feature(_ geometry: [UInt32], type: MapboxVectorTile.GeometryType = .line) throws
        -> MapboxVectorTile.Feature {
        let layer = VectorTileFixture.Layer(name: "cliffs", features: [.init(type: type, geometry: geometry)])
        return try #require(try VectorTileFixture.decoded([layer]).layers["cliffs"]?.features.first)
    }

    private func geometry(drawing target: VectorTileAddress = tile) -> VectorTileGeometry {
        VectorTileGeometry(extent: Self.grid, source: Self.tile, target: target)
    }

    @Test("a cliff that runs far off its tile ends near it, with what came before", arguments: [
        (farAway, 0), (-farAway, 0), (0, farAway), (0, -farAway),
    ])
    func farPointEndsALine(far: (Int, Int)) throws {
        let cliff = try feature(VectorTileFixture.line([(0, 0), (Self.grid / 2, Self.grid / 2), far, (0, 0)]))
        let geometry = geometry()
        let middle = geometry.frame.width / 2

        #expect(geometry.lines(of: cliff) == [[.zero, CGPoint(x: middle, y: middle)]])
        #expect(geometry.frame.contains(geometry.path(of: cliff).boundingBox))
    }

    /// The number of teeth, arrows and names worked out goes by a line's
    /// length on the picture, which overzoom multiplies.
    @Test("a far point is as far on a tile drawn deeper than its archive")
    func farPointOnADeeperTile() throws {
        let deeper = VectorTileAddress(z: Self.tile.z + 3, x: Self.tile.x * 8 + 5, y: Self.tile.y * 8 + 2)
        let geometry = geometry(drawing: deeper)
        let near = try feature(VectorTileFixture.line([(0, 0), (Self.grid * 3 / 2, 0)]))
        let far = try feature(VectorTileFixture.line([(0, 0), (Self.grid * 5 / 2, 0)]))

        #expect(geometry.lines(of: near).first?.count == 2)
        #expect(geometry.lines(of: far).first?.count == 1)
    }

    /// The basemap keeps the water's names half a tile outside it, the
    /// furthest either archive keeps anything.
    @Test("a point half a tile outside its tile, on any side, is kept")
    func bufferIsKept() throws {
        let half = Self.grid / 2
        let corners = [(-half, -half), (Self.grid + half, -half), (-half, Self.grid + half), (Self.grid + half, half)]
        let names = try feature(VectorTileFixture.points(corners), type: .point)

        #expect(geometry().points(of: names).count == corners.count)
    }
}
