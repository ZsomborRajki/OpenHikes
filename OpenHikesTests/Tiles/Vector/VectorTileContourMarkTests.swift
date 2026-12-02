//
//  VectorTileContourMarkTests.swift
//  OpenHikesTests
//
//  Where a tile tries the height it writes along a relief map's line: one
//  mark on every other tile, scattered about its middle by the tile's own
//  address, the same at every launch. Which line takes the figure there is
//  `VectorTileContourFiguresTests`.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Vector tile contour marks")
struct VectorTileContourMarkTests {
    private typealias Figures = VectorTileContourFigures

    private static let side = CGFloat(VectorTileRasterizer.pixelSize)
    private static let frame = CGRect(x: 0, y: 0, width: side, height: side)

    @Test("every other tile has a mark, so no two tiles side by side each carry a figure")
    func everyOtherTileIsMarked() {
        for row in 0..<6 {
            for column in 0..<6 {
                let address = VectorTileAddress(z: 15, x: 17_780 + column, y: 11_500 + row)
                let isMarked = Figures.mark(of: address, in: Self.frame) != nil
                #expect(isMarked == (column + row).isMultiple(of: 2))
            }
        }
    }

    @Test("a tile's mark is about its middle, its own, and where it was at the last drawing")
    func markIsScattered() throws {
        let middle = Self.frame.insetBy(dx: Self.side / 4, dy: Self.side / 4)
        var marks: Set<[Int]> = []
        for row in 0..<8 {
            for column in 0..<8 where (column + row).isMultiple(of: 2) {
                let address = VectorTileAddress(z: 14, x: 8890 + column, y: 5750 + row)
                let mark = try #require(Figures.mark(of: address, in: Self.frame))
                #expect(middle.contains(mark))
                #expect(Figures.mark(of: address, in: Self.frame) == mark)
                marks.insert([Int(mark.x), Int(mark.y)])
            }
        }
        #expect(marks.count == 32, "no two of them in one place")
        // Across the middle, not gathered in a corner of it.
        #expect(marks.contains { CGFloat($0[0]) < Self.side / 2 } && marks.contains { CGFloat($0[0]) > Self.side / 2 })
        #expect(marks.contains { CGFloat($0[1]) < Self.side / 2 } && marks.contains { CGFloat($0[1]) > Self.side / 2 })
    }

    /// A `Hasher` is seeded anew at each launch, and a mark worked out with
    /// one would move every figure of the map at every launch, off the
    /// copies of the tiles beside it that the cache still holds.
    @Test("the scatter is the same at every launch")
    func scatterIsPinned() {
        let scatter = Figures.scatter(of: VectorTileAddress(z: 16, x: 35_566, y: 23_004))
        let beside = Figures.scatter(of: VectorTileAddress(z: 16, x: 35_567, y: 23_005))

        #expect(scatter.across.isApproximatelyEqual(to: 0.354851842, absoluteTolerance: 1e-8))
        #expect(scatter.down.isApproximatelyEqual(to: 0.022039413, absoluteTolerance: 1e-8))
        #expect(beside.across != scatter.across && beside.down != scatter.down)
    }

    @Test("a tile's zoom, column and row each have bits of their own in the seed, the deepest tile's too")
    func seedPacksTheAddress() {
        let deepest = VectorTileAddress(z: 19, x: (1 << 19) - 1, y: (1 << 19) - 2)
        let field = (UInt64(1) << Figures.coordinateBits) - 1

        let seed = Figures.seed(of: deepest)

        #expect(seed >> (2 * Figures.coordinateBits) == 19)
        #expect((seed >> Figures.coordinateBits) & field == (1 << 19) - 1)
        #expect(seed & field == (1 << 19) - 2)
    }
}
