//
//  SamplePhoto.swift
//  OpenHikesTests
//

import UIKit

/// The photograph of a test that does not mind which one it has: a teal square.
///
/// The bytes are real, because the store asks ImageIO what they are, and carry
/// no date, place or credit. They are the same bytes every time, so a test that
/// has to tell two photographs apart draws one of another size.
nonisolated enum SamplePhoto {
    static let png = image().pngData() ?? Data()
    static let jpeg = image().jpegData(compressionQuality: quality) ?? Data()

    private static let quality = 0.9
    private static let side = 24

    /// `width` and `height` are pixels, whatever the simulator's scale.
    static func image(width: Int = side, height: Int = side) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
