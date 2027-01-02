//
//  HikePhotoStoreTests+Encoding.swift
//  OpenHikesTests
//
//  What a captured frame keeps when its orientation is baked into its pixels.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

extension HikePhotoStoreTests {
    /// A flat color as a camera hands it over, in Display P3 with the phone
    /// upright or on its side.
    nonisolated private static func capture(_ color: [CGFloat], turned: UIImage.Orientation) throws -> UIImage {
        let context = try displayP3Bitmap(width: 64, height: 48)
        let space = try #require(context.colorSpace)
        context.setFillColor(try #require(CGColor(colorSpace: space, components: color + [1])))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return UIImage(cgImage: try #require(context.makeImage()), scale: 1, orientation: turned)
    }

    /// The middle pixel of an encoded photograph, in Display P3.
    nonisolated private static func middle(of data: Data) throws -> [Int] {
        let image = try #require(UIImage(data: data)?.cgImage)
        let context = try displayP3Bitmap(width: 1, height: 1)
        context.draw(
            image,
            in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height)
        )
        let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<3).map { Int(pixel[$0]) }
    }

    nonisolated private static func displayP3Bitmap(width: Int, height: Int) throws -> CGContext {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        return try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
    }

    @Test(
        "a capture keeps its wide color whichever way the phone was held",
        arguments: [[0.95, 0.45, 0.1], [0.35, 0.8, 0.1], [1, 0, 0]] as [[CGFloat]],
        [UIImage.Orientation.up, .right]
    )
    func encodeKeepsWideColor(color: [CGFloat], turned: UIImage.Orientation) async throws {
        let store = PhotoStoreSandbox().store
        let stored = try await offMain {
            let frame = try Self.capture(color, turned: turned)
            return try Self.middle(of: #require(store.encode(frame)))
        }

        for (found, made) in zip(stored, color) {
            #expect(abs(found - Int((made * 255).rounded())) <= 3, "\(stored) for \(color)")
        }
    }

    /// Spaces a `CGContext` at 8 bits has, and some it refuses.
    @Test(
        "an upright frame is stored in any color space",
        arguments: [
            CGColorSpace.extendedDisplayP3,
            CGColorSpace.genericCMYK,
            CGColorSpace.genericGrayGamma2_2,
            CGColorSpace.displayP3_HLG,
        ].map { $0 as String }
    )
    func encodeTakesAnyColorSpace(name: String) async throws {
        let store = PhotoStoreSandbox().store
        let stored = try await offMain {
            let space = try #require(CGColorSpace(name: name as CFString))
            let samples = space.model == .rgb ? 4 : space.numberOfComponents
            let pixels = [UInt16](repeating: 0x3000, count: 64 * 48 * samples)
            let alpha: CGImageAlphaInfo = space.model == .rgb ? .noneSkipLast : .none
            let layout = alpha.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
                | (CGColorSpaceUsesExtendedRange(space) ? CGBitmapInfo.floatComponents.rawValue : 0)
            let provider = try #require(CGDataProvider(data: pixels.withUnsafeBytes { Data($0) } as CFData))
            let frame = try #require(CGImage(
                width: 64,
                height: 48,
                bitsPerComponent: 16,
                bitsPerPixel: 16 * samples,
                bytesPerRow: 64 * 2 * samples,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: layout),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            ))
            let upright = try #require(store.encode(UIImage(cgImage: frame, scale: 1, orientation: .right)))
            let level = try #require(store.encode(UIImage(cgImage: frame)))
            return (
                size: try #require(UIImage(data: upright)).size,
                upright: try Self.middle(of: upright),
                level: try Self.middle(of: level)
            )
        }

        #expect(stored.size == CGSize(width: 48, height: 64))
        for (turned, kept) in zip(stored.upright, stored.level) {
            #expect(abs(turned - kept) <= 3, "\(stored)")
        }
    }

    /// Red above blue as it is seen, whatever way round its pixels are.
    @Test("a turned capture is stored the way it is seen", arguments: [UIImage.Orientation.right, .left, .down])
    func encodeTurnsTheFrame(turned: UIImage.Orientation) async throws {
        let store = PhotoStoreSandbox().store
        let seen = try await offMain {
            let context = try Self.displayP3Bitmap(width: 64, height: 48)
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            // The edge that is at the bottom once turned.
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            switch turned {
            case .right: context.fill(CGRect(x: 32, y: 0, width: 32, height: 48))
            case .left: context.fill(CGRect(x: 0, y: 0, width: 32, height: 48))
            default: context.fill(CGRect(x: 0, y: 24, width: 64, height: 24))
            }
            let pixels = try #require(context.makeImage())
            let stored = try #require(store.encode(UIImage(cgImage: pixels, scale: 1, orientation: turned)))
            let image = try #require(UIImage(data: stored)?.cgImage)
            let top = try #require(image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: 8)))
            let data = try #require(UIImage(cgImage: top).jpegData(compressionQuality: 1))
            return (size: CGSize(width: image.width, height: image.height), top: try Self.middle(of: data))
        }

        #expect(seen.size == (turned == .down ? CGSize(width: 64, height: 48) : CGSize(width: 48, height: 64)))
        #expect(seen.top[0] > 200 && seen.top[2] < 60, "\(seen.top)")
    }
}
