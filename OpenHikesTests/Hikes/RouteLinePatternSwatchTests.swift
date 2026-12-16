//
//  RouteLinePatternSwatchTests.swift
//  OpenHikesTests
//
//  *Route Style*'s previews stand on the map's ground rather than the
//  sheet's, so a line whose border follows the map can be read in them
//  whatever appearance the phone is in. Drawn and measured, because what is
//  promised is contrast: a white line in the dark map's white border on the
//  sheet's light glass came to 1.2 to 1.
//

@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing
import UIKit

@Suite("Route line swatches")
struct RouteLinePatternSwatchTests {
    /// What WCAG asks of a shape that has to be made out.
    private static let leastContrast = 3.0
    private static let size = CGSize(width: 60, height: 26)

    /// A pixel's relative luminance, as WCAG works it out.
    private static func luminance(_ image: CGImage, x: Int, y: Int) throws -> Double {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &bytes,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        #expect(bytes[3] == .max, "a swatch is opaque, so nothing behind it can change how it reads")
        let channels = bytes.prefix(3).map { byte in
            let encoded = Double(byte) / 255
            return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    /// The contrast between the middle of the line and the ground above it.
    private static func contrast(of tint: Color, onDarkMap isDark: Bool, phone: ColorScheme) throws -> Double {
        let swatch = RouteLinePatternSwatch(
            pattern: .solid,
            tint: tint,
            border: RouteStyle.defaultBorder(onDarkMap: isDark)
        )
        .frame(width: size.width, height: size.height)
        .routeSwatchGround(onDarkMap: isDark, cornerRadius: 0)
        .environment(\.colorScheme, phone)
        let image = try #require(ImageRenderer(content: swatch).cgImage)
        let line = try luminance(image, x: image.width / 2, y: image.height / 2)
        let ground = try luminance(image, x: image.width / 2, y: 2)
        return (max(line, ground) + 0.05) / (min(line, ground) + 0.05)
    }

    /// A line the colour of its own border is the hardest one to make out:
    /// nothing but the ground tells its shape.
    @Test("a line the colour of the map's border stands off its swatch", arguments: [false, true], [
        ColorScheme.light, .dark,
    ])
    func lineStandsOffItsSwatch(onDarkMap: Bool, phone: ColorScheme) throws {
        let border = RouteStyle.defaultBorder(onDarkMap: onDarkMap)
        let contrast = try Self.contrast(of: border, onDarkMap: onDarkMap, phone: phone)
        #expect(contrast >= Self.leastContrast, "\(contrast)")
    }
}
