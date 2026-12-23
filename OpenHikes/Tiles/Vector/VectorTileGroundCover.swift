//
//  VectorTileGroundCover.swift
//  OpenHikes
//
//  Where a drawn tile's ground is no longer seen, for the heights written along
//  a relief map's lines (``VectorTileContourFigures``): one set down on a road,
//  or afloat on a lake, reads as the road's or the lake's. Water, buildings and
//  ways cover the ground, and so does every line and mark over it. An area,
//  however tinted, is ground. No tunnel covers anything, a stream's culvert
//  included.
//

import Algorithms
import CoreGraphics
import Foundation

nonisolated struct VectorTileGroundCover: Sendable {
    /// Pixels on a side: the picture's own.
    let side: Int
    /// How much of each pixel is covered, 0 to 255, row by row from the
    /// picture's top.
    let coverage: [UInt8]

    /// Whether anything covers the ground inside `frame`, in the picture's
    /// pixels. A pixel any of which is covered is covered: a bridleway at zoom
    /// 13 is less than a pixel wide, and between two rows covers less than half
    /// of either.
    func covers(_ frame: CGRect) -> Bool {
        guard let columns = pixels(from: frame.minX, to: frame.maxX),
              let rows = pixels(from: frame.minY, to: frame.maxY)
        else { return false }
        return coverage.withUnsafeBufferPointer { coverage in
            product(rows, columns).contains { row, column in coverage[row * side + column] > 0 }
        }
    }

    /// The pixels along one side of the picture that a stretch from `low`
    /// to `high` touches, or `nil` where it lies beyond the picture.
    private func pixels(from low: CGFloat, to high: CGFloat) -> Range<Int>? {
        guard low < CGFloat(side), high > 0, low < high else { return nil }
        return max(Int(low.rounded(.down)), 0)..<min(Int(high.rounded(.up)), side)
    }
}

nonisolated extension VectorTilePainter {
    /// What covers this tile's ground, or `nil` where the picture of it
    /// could not be made.
    func groundCover() -> VectorTileGroundCover? {
        let side = VectorTileRasterizer.pixelSize
        guard let mask = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ) else { return nil }
        // As the tile's own picture: its grid runs down the page.
        mask.translateBy(x: 0, y: CGFloat(side))
        mask.scaleBy(x: 1, y: -1)
        let painter = VectorTilePainter(
            context: mask,
            reading: reading,
            details: details,
            language: language,
            height: height,
            points: points,
            palette: palette
        )
        painter.paintWater(culverts: false)
        painter.paintWaterStructures()
        painter.paintBarriers()
        painter.paintBuildings()
        painter.paintCliffs()
        painter.paintWayCover()
        painter.paintBoundaries()
        painter.paintPowerLines()
        painter.paintTrees()
        guard let data = mask.data else { return nil }
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: side * side)
        return VectorTileGroundCover(side: side, coverage: Array(bytes))
    }
}
