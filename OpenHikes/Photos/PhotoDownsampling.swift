//
//  PhotoDownsampling.swift
//  OpenHikes
//
//  Reading a photograph file at the size it is going to be drawn. Once for
//  every reader, because one without `WithTransform` would draw a portrait
//  photograph on its side.
//

import CoreGraphics
import Foundation
import ImageIO

nonisolated enum PhotoDownsampling {
    /// At most `maxPixelSize` on its longest edge, or `nil` for a file ImageIO
    /// cannot read. The whole decode happens here, not at the first draw, so
    /// call it off the main actor.
    ///
    /// Not a decode scaled down, which would hold the full-size bitmap: tens of
    /// megabytes for a capture, against one. `FromImageAlways`, or ImageIO
    /// hands back whatever thumbnail the file embeds.
    static func image(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return image(from: source, maxPixelSize: maxPixelSize)
    }

    static func image(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return image(from: source, maxPixelSize: maxPixelSize)
    }

    private static func image(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary
        )
    }
}
