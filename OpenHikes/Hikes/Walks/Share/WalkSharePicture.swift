//
//  WalkSharePicture.swift
//  OpenHikes
//
//  What a share card is drawn on: one of the hike's photographs, a picture
//  from the library, or the trail on a map for a hike with no photographs.
//
//  A picture carries a small blurred copy of itself. A box's card backing is
//  that copy showing through, which is frosted glass the export can draw:
//  `ImageRenderer` draws no material, so a backing made of one would arrive
//  as nothing in the picture that is sent — see ``WalkShareCanvas``.
//

import CoreGraphics
import CoreImage
import Foundation
import UIKit

/// Where a card's picture came from, which is what the editor's strip marks
/// as chosen.
nonisolated enum WalkSharePictureSource: Hashable, Sendable {
    /// A picture from the photo library that the app never filed.
    case library
    /// The trail drawn on a map.
    case map
    /// One of the hike's own photographs, by its id.
    case photo(UUID)
}

nonisolated struct WalkSharePicture: Sendable {
    let image: PhotoImage
    /// ``image`` small and blurred, drawn under a box's card backing with the
    /// same framing, so it lines up with the picture around the box.
    let blurred: PhotoImage
    /// Whether this is the trail on a map. A map is drawn to the card's own
    /// shape with the trail fitted on it and its maker's mark in a corner, so
    /// it is neither moved nor zoomed, and the route box, which would draw
    /// the same line twice, stays off it.
    let isMap: Bool

    /// The picture with its blurred copy made, off the main actor.
    @concurrent
    static func make(from image: PhotoImage, isMap: Bool) async -> Self {
        Self(image: image, blurred: WalkShareBlur.blurred(image) ?? image, isMap: isMap)
    }
}

/// The blurred copy a card backing shows through.
nonisolated enum WalkShareBlur {
    /// The copy's longer side in pixels. Small on purpose: a blur has no
    /// detail to keep, and the copy is stretched back over the card.
    static let side: CGFloat = 96
    /// The blur's radius in the copy's pixels: about a sixth of the card's
    /// width once stretched, which leaves colour and no shape.
    static let radius: CGFloat = 6

    /// `image` drawn ``side`` pixels along its longer side and blurred, with
    /// its edges held so the blur does not fade to nothing along them, or
    /// `nil` for an image with no size.
    static func blurred(_ image: PhotoImage) -> PhotoImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = side / max(size.width, size.height)
        let small = CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // Drawn through UIKit, which applies the image's own orientation.
        let drawn = UIGraphicsImageRenderer(size: small, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: small))
        }
        guard let source = drawn.cgImage else { return nil }
        let input = CIImage(cgImage: source)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
        guard let result = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return PhotoImage(cgImage: result)
    }
}
