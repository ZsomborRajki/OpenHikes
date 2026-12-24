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
    private static func luminance(_ pixel: Picture.Pixel) -> Double {
        #expect(pixel.alpha == 255, "a swatch is opaque, so nothing behind it can change how it reads")
        let channels = [pixel.red, pixel.green, pixel.blue].map { channel in
            let encoded = Double(channel) / 255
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
        let picture = try Picture(of: swatch)
        let line = luminance(picture[picture.width / 2, picture.height / 2])
        let ground = luminance(picture[picture.width / 2, 2])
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
