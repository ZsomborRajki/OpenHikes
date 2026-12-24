//
//  Picture.swift
//  OpenHikesTests
//
//  What was drawn, pixel by pixel.
//

import CoreGraphics
import SwiftUI
import Testing

/// A picture's pixels, drawn into a bitmap of known layout. An image's own
/// bytes are in whatever order, depth and color space it was made in, and a
/// JPEG gives its compressed ones.
nonisolated struct Picture {
    /// Of 255 each, the colors premultiplied.
    struct Pixel {
        let red: Int
        let green: Int
        let blue: Int
        let alpha: Int
    }

    let width: Int
    let height: Int
    /// Four bytes a pixel, red first and premultiplied, row by row from the
    /// top.
    let rgba: [UInt8]

    /// An image that cannot be read fails the test rather than coming back
    /// black. `colorSpace` is sRGB for every picture; one that is not RGB
    /// cannot be read into.
    init(_ image: CGImage, in colorSpace: CFString = CGColorSpace.sRGB) throws {
        let space = try #require(CGColorSpace(name: colorSpace))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        // The context draws through the pointer, which is good only in here.
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        width = image.width
        height = image.height
        rgba = pixels
    }

    /// `view` at `size`, or at its own, and `scale` pixels a point.
    @MainActor
    init(of view: some View, size: CGSize? = nil, scale: CGFloat = 1) throws {
        let renderer = ImageRenderer(content: view.frame(width: size?.width, height: size?.height))
        renderer.scale = scale
        try self.init(#require(renderer.cgImage, "the view should render"))
    }

    /// The pixel in column `x` and row `y`, from the top left.
    subscript(x: Int, y: Int) -> Pixel {
        let offset = (y * width + x) * 4
        return Pixel(
            red: Int(rgba[offset]),
            green: Int(rgba[offset + 1]),
            blue: Int(rgba[offset + 2]),
            alpha: Int(rgba[offset + 3])
        )
    }

    /// The pixel at `point`, in pixels from the top left, to the nearest
    /// whole one.
    func pixel(at point: CGPoint) throws -> Pixel {
        let x = point.x.rounded(), y = point.y.rounded()
        // Before `Int`, which traps on a point no picture reaches.
        let isInside = (0..<CGFloat(width)).contains(x) && (0..<CGFloat(height)).contains(y)
        try #require(isInside, "\(point) is off the picture")
        return self[Int(x), Int(y)]
    }
}
