//
//  HikePhotoStore+Encoding.swift
//  OpenHikes
//
//  A frame from the camera as the JPEG the store keeps.
//

import Algorithms
import CoreGraphics
import UIKit

nonisolated extension HikePhotoStore {
    /// Visually indistinguishable from the original, at about a third of the
    /// bytes.
    private static let captureQuality = 0.9

    /// JPEG bytes for a captured frame, with the camera's orientation baked
    /// into the pixels: the tag is honored by what reads through ImageIO and by
    /// nothing that reads the raw buffer. A frame that cannot be redrawn keeps
    /// its tag, because there is no other copy of it.
    func encode(_ image: UIImage) -> Data? {
        assertOffMainThread("Photo encoding must stay off the main thread")
        let upright = image.imageOrientation == .up ? image : Self.turned(image) ?? image
        return upright.jpegData(compressionQuality: Self.captureQuality)
    }

    /// `image` redrawn the way it is seen, in its own color space and at 8 bits.
    /// A `UIGraphicsImageRenderer` makes a 64-bit bitmap in extended sRGB for a
    /// Display P3 frame, and `jpegData` cuts off what lies outside sRGB.
    ///
    /// Display P3 stands in for a space no 8-bit bitmap can have, as an
    /// extended range or CMYK.
    private static func turned(_ image: UIImage) -> UIImage? {
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let context = [image.cgImage?.colorSpace, CGColorSpace(name: CGColorSpace.displayP3)].firstNonNil { space in
            space.flatMap { space in
                CGContext(
                    data: nil,
                    width: Int(size.width.rounded()),
                    height: Int(size.height.rounded()),
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
            }
        }
        guard let context else { return nil }
        // UIKit draws from the top down.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
        return context.makeImage().map { UIImage(cgImage: $0) }
    }
}
