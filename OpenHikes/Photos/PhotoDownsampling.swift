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

/// How much of a photograph a tier keeps, for the two tiers every shape of
/// photograph goes through. Bounded by its longest edge, a panorama is left a
/// fifth of the height a 4:3 photograph has, and its height is what fills a
/// frame.
nonisolated struct PhotoDetail {
    /// The longest edge of a 4:3 photograph. A longer one keeps its area.
    let longEdge: Int
    /// What the short edge never falls under, while the long one has room.
    var leastShortEdge = 0
    var mostLongEdge = Int.max

    private static let commonRatio = 4.0 / 3

    /// The longest edge to decode a picture of `width` by `height` pixels to.
    func maxPixelSize(width: Int, height: Int) -> Int {
        guard width > 0, height > 0 else { return longEdge }
        let ratio = Double(max(width, height)) / Double(min(width, height))
        guard ratio > Self.commonRatio else { return longEdge }
        let sameArea = Double(longEdge) * (ratio / Self.commonRatio).squareRoot()
        let wanted = max(sameArea, Double(leastShortEdge) * ratio).rounded(.up)
        return Int(min(wanted, Double(mostLongEdge), Double(max(width, height))))
    }
}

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

    /// The same, as large as `detail` has it for the picture's shape.
    static func image(at url: URL, detail: PhotoDetail) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let maxPixelSize = detail.maxPixelSize(
            width: properties?[kCGImagePropertyPixelWidth as String] as? Int ?? 0,
            height: properties?[kCGImagePropertyPixelHeight as String] as? Int ?? 0
        )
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
