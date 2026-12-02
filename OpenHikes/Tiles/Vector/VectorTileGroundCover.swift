//
//  VectorTileGroundCover.swift
//  OpenHikes
//
//  Where a drawn tile's ground is no longer seen: under the water, what
//  stands in it, the buildings, the roads, railways and paths, and every
//  line and mark drawn over the ground: cliffs and ridges, fences, walls
//  and hedges, power lines, borders and trees. A height written along a
//  line of the relief stands on the ground the line is drawn on
//  (``VectorTileContourFigures``), and one set down on a road, or afloat on
//  a lake over a line the water hides, reads as the road's or the lake's,
//  while its halo rubs out a stretch of a cliff's teeth or a fence.
//
//  An area is ground, whatever the style tints or patterns it with, the
//  band along a park's or a military area's edge included: a figure may
//  stand in a wood as on a meadow.
//
//  The painter draws the water, the buildings and the lines and marks over
//  the ground once more, into a picture that keeps only how much of each
//  pixel they cover, so whatever the style draws a river or a cliff as is
//  what the figure keeps off. The ways are drawn into it solid, each as
//  wide as the style draws it at the zoom
//  (``VectorTilePainter/paintWayCover()``), because their own strokes are
//  no measure of where they are: a path is drawn broken and see-through,
//  and a tunnel, drawn faint as ground with a way under it, is drawn with
//  a solid casing. No tunnel covers anything, a stream's culvert
//  included.
//
//  A pixel any of which is covered is covered: a bridleway at zoom 13 is
//  drawn less than a pixel of the picture wide, and along the edge between
//  two rows of pixels covers less than half of either.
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
    /// pixels: any of any pixel it touches. Nothing does beyond the
    /// picture's edges.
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
            tile: tile,
            details: details,
            source: source,
            target: target,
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
