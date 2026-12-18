//
//  TrailStrokeBitmap.swift
//  OpenHikesSharedTests
//
//  What `TrailStroke` draws, as pixels a suite can read. A canvas cannot be
//  asked afterwards what it painted, so the suites that hold the line's look
//  draw it into a small bitmap and read that.
//

import CoreGraphics
@testable import OpenHikesShared
import SwiftUI
import Testing

/// A drawing's premultiplied RGBA bytes, top row first, one pixel a point.
struct TrailStrokeBitmap {
    static let width = 100
    static let height = 40

    let bytes: [UInt8]

    /// The pixel whose top-left corner is the point (`x`, `row`).
    func pixel(x: Int, row: Int) -> [UInt8] {
        let start = (row * Self.width + x) * 4
        return Array(bytes[start..<start + 4])
    }

    @MainActor
    static func draw(
        _ pieces: TrailStroke.Pieces,
        tint: Color,
        lineWidth: CGFloat,
        casing: TrailStroke.Casing,
        liveFixPoint: CGPoint? = nil,
        marks: TrailStroke.Marks = .unmarked
    ) throws -> Self {
        let renderer = ImageRenderer(
            content: Canvas { context, _ in
                TrailStroke.draw(
                    pieces,
                    liveFixPoint: liveFixPoint,
                    style: TrailStroke.Style(tint: tint, lineWidth: lineWidth, casing: casing),
                    marks: marks,
                    in: &context
                )
            }
            .frame(width: CGFloat(width), height: CGFloat(height))
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let copied = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(copied)
        return Self(bytes: pixels)
    }
}
