//
//  CGImage+RGBA.swift
//  OpenHikes
//
//  A picture made from its pixels, for what the map works out a byte at a time.
//

import CoreGraphics
import Foundation

nonisolated extension CGImage {
    private static let bytesPerPixel = 4

    /// The sRGB picture of `bytes`, four to a pixel, red first and the colors
    /// already multiplied by the opacity, row by row from the top, or `nil` if
    /// it could not be made.
    static func rgba(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData)
        else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8 * bytesPerPixel,
            bytesPerRow: width * bytesPerPixel,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
