//
//  VectorTileGroundCover.swift
//  OpenHikes
//
//  Where a drawn tile's ground is no longer seen: under the water, what
//  stands in it, the buildings, and the roads, railways and paths. A height
//  written along a line of the relief stands on the ground the line is
//  drawn on (``VectorTileContourFigures``), and one set down on a road, or
//  afloat on a lake over a line the water hides, reads as the road's or
//  the lake's.
//
//  The painter draws those layers once more, into a picture that keeps
//  only how much of each pixel they cover, so whatever the style draws a
//  road or a river as, however wide at whatever zoom, is what the figure
//  keeps off: nothing here knows a width. A tunnel is drawn faint, as
//  ground with a road under it, and covers nothing.
//

import CoreGraphics
import Foundation

nonisolated struct VectorTileGroundCover: Sendable {
    /// Pixels on a side: the picture's own.
    let side: Int
    /// How much of each pixel is covered, 0 to 255, row by row from the
    /// picture's top.
    let coverage: [UInt8]

    /// A pixel covered by more than this is not ground: over half, so the
    /// soft edge of a line is not the line, nor a tunnel a road.
    static let threshold: UInt8 = 127

    /// Whether anything covers the ground inside `frame`, in the picture's
    /// pixels. Nothing does beyond the picture's edges.
    func covers(_ frame: CGRect) -> Bool {
        guard let columns = pixels(from: frame.minX, to: frame.maxX),
              let rows = pixels(from: frame.minY, to: frame.maxY)
        else { return false }
        return coverage.withUnsafeBufferPointer { coverage in
            rows.contains { row in
                columns.contains { coverage[row * side + $0] > Self.threshold }
            }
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
        painter.paintWater()
        painter.paintWaterStructures()
        painter.paintBuildings()
        painter.paintRoads()
        guard let data = mask.data else { return nil }
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: side * side)
        return VectorTileGroundCover(side: side, coverage: Array(bytes))
    }
}
