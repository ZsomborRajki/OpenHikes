//
//  WalkShareFrost.swift
//  OpenHikes
//
//  What shows through a box's card backing: the picture's blurred copy where
//  the box is, framed as the picture is, under a dark tint.
//
//  The tint under the figures is as dark as white text needs over the part of
//  the picture it covers, and no darker. One tint for every picture would
//  leave the figures at about 1.9:1 over snow, or be a dark slab over every
//  other photograph. So the blurred copy is read for how bright it is
//  (``WalkShareGround``), and darkened to ``WalkShareMetrics/legibleGround``.
//  The route and the profile have a casing, and keep the light tint on any.
//
//  Drawn here rather than by each box, because only the canvas knows where a
//  box is at every moment of a drag.
//

import CoreGraphics
import OpenHikesShared
import SwiftUI
import UIKit

struct WalkShareFrostPatch {
    let bounds: Anchor<CGRect>
    let cornerRadius: CGFloat
    /// Whether the box is white text, which the tint keeps legible.
    let isText: Bool
}

struct WalkShareFrostKey: PreferenceKey {
    static let defaultValue: [WalkShareFrostPatch] = []

    static func reduce(value: inout [WalkShareFrostPatch], nextValue: () -> [WalkShareFrostPatch]) {
        value.append(contentsOf: nextValue())
    }
}

/// In the card's points.
struct WalkShareFrostPlacement: Equatable {
    let frame: CGRect
    let cornerRadius: CGFloat
    let isText: Bool
}

/// The blurred copy cut to each box with a card backing, under its tint.
struct WalkShareFrostLayer: View {
    let picture: WalkSharePicture?
    let frame: WalkSharePhotoFrame
    /// What a card with no picture yet is drawn on.
    let tint: Color
    let size: CGSize
    let patches: [WalkShareFrostPlacement]

    var body: some View {
        ZStack(alignment: .topLeading) {
            WalkSharePictureLayer(picture: picture, blurred: true, frame: frame, tint: tint, size: size)
                .mask { shapes { _ in .black } }
            shapes { .black.opacity(Self.tintOpacity(of: $0, picture: picture, frame: frame, canvas: size)) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func shapes(filled fill: @escaping (WalkShareFrostPlacement) -> Color) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(patches.indices, id: \.self) { index in
                let patch = patches[index]
                RoundedRectangle(cornerRadius: patch.cornerRadius)
                    .fill(fill(patch))
                    .frame(width: patch.frame.width, height: patch.frame.height)
                    .position(x: patch.frame.midX, y: patch.frame.midY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// As dark as white text needs over the picture under `patch`, or
    /// ``WalkShareMetrics/backingOpacity`` for a line, and for a card with no
    /// picture to read.
    static func tintOpacity(
        of patch: WalkShareFrostPlacement,
        picture: WalkSharePicture?,
        frame: WalkSharePhotoFrame,
        canvas: CGSize
    ) -> CGFloat {
        guard patch.isText, let picture, let ground = picture.ground else { return WalkShareMetrics.backingOpacity }
        let share = frame.share(of: patch.frame, image: picture.image.size, canvas: canvas)
        return WalkShareMetrics.backingOpacity(over: ground.brightest(in: share))
    }
}

/// How bright a picture's blurred copy is, cell by cell.
nonisolated struct WalkShareGround: Equatable, Sendable {
    let columns: Int
    let rows: Int
    /// Row by row from the top: the gray of the same luminance as sRGB writes
    /// it, 0 for black and 1 for white.
    let cells: [Float]

    /// A pixel a cell, or `nil` for an image with no pixels to read. The copy
    /// is small (``WalkShareBlur/side``), so this is a few thousand.
    init?(_ image: PhotoImage) {
        guard let source = image.cgImage, source.width > 0, source.height > 0 else { return nil }
        let width = source.width
        let height = source.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            // A bitmap context keeps its top row first.
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let linear = (0...255).map { Self.linear(Float($0) / 255) }
        cells = (0..<(width * height)).map { index in
            let pixel = index * 4
            let luminance = SRGB.red * linear[Int(bytes[pixel])]
                + SRGB.green * linear[Int(bytes[pixel + 1])]
                + SRGB.blue * linear[Int(bytes[pixel + 2])]
            return Self.encoded(luminance)
        }
        columns = width
        rows = height
    }

    /// The brightest cell `rect` reaches, `rect` given as shares of the
    /// picture's size, or 0 where it reaches none.
    func brightest(in rect: CGRect) -> CGFloat {
        let edges = [rect.minX, rect.maxX, rect.minY, rect.maxY]
        guard edges.allSatisfy(\.isFinite) else { return 0 }
        func cells(from low: CGFloat, to high: CGFloat, of count: Int) -> Range<Int> {
            let first = Int((low.clamped(to: 0...1) * CGFloat(count)).rounded(.down))
            let last = Int((high.clamped(to: 0...1) * CGFloat(count)).rounded(.up))
            return min(first, count)..<max(min(last, count), min(first, count))
        }
        let across = cells(from: rect.minX, to: rect.maxX, of: columns)
        let down = cells(from: rect.minY, to: rect.maxY, of: rows)
        var brightest: Float = 0
        for row in down {
            for column in across {
                brightest = max(brightest, self.cells[row * columns + column])
            }
        }
        return CGFloat(brightest)
    }

    /// IEC 61966-2-1, and the weights its primaries carry in luminance.
    private enum SRGB {
        static let red: Float = 0.2126
        static let green: Float = 0.7152
        static let blue: Float = 0.0722
        static let gamma: Float = 2.4
        static let slope: Float = 12.92
        static let offset: Float = 0.055
        static let encodedKnee: Float = 0.04045
        static let linearKnee: Float = 0.0031308
    }

    /// An sRGB component as light, from 0 to 1.
    private static func linear(_ component: Float) -> Float {
        guard component > SRGB.encodedKnee else { return component / SRGB.slope }
        return pow((component + SRGB.offset) / (1 + SRGB.offset), SRGB.gamma)
    }

    /// Light from 0 to 1 as sRGB writes it.
    private static func encoded(_ light: Float) -> Float {
        guard light > SRGB.linearKnee else { return light * SRGB.slope }
        return (1 + SRGB.offset) * pow(light, 1 / SRGB.gamma) - SRGB.offset
    }
}
