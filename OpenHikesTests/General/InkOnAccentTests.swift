//
//  InkOnAccentTests.swift
//  OpenHikesTests
//
//  What is drawn on the accent color can be read in both appearances. Drawn in
//  a window and measured, because the glass changes both the tint and what is
//  written on it, and only a window draws the glass and the asset's green.
//

@testable import OpenHikes
import SwiftUI
import Testing
import UIKit

@Suite("What is drawn on the accent color")
struct InkOnAccentTests {
    /// What WCAG asks of text, and of a glyph.
    private static let leastForText = 4.5
    private static let leastForGlyphs = 3.0
    private static let size = CGSize(width: 90, height: 60)

    /// The contrast between the lightest and the darkest of `view`, which are the
    /// ink and its ground. Clear of the edges, where glass draws its rim. `rows`
    /// is the part of its height to look at, from the top.
    private static func contrast(
        of view: some View,
        in style: UIUserInterfaceStyle,
        rows: Range<Double> = 0..<1
    ) throws -> Double {
        let filling = view.frame(width: size.width, height: size.height).ignoresSafeArea()
        let hosted = try HostedWindow(filling, size: size)
        defer { hosted.dismiss() }
        hosted.window.overrideUserInterfaceStyle = style
        hosted.render()
        let bounds = hosted.window.bounds
        let drawn = UIGraphicsImageRenderer(bounds: bounds.insetBy(dx: 8, dy: 8)).image { _ in
            hosted.window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        let picture = try Picture(#require(drawn.cgImage))
        let height = Double(picture.height)
        let luminances = (Int(rows.lowerBound * height)..<Int(rows.upperBound * height)).flatMap { y in
            (0..<picture.width).map { x in luminance(picture[x, y]) }
        }
        let darkest = try #require(luminances.min())
        let lightest = try #require(luminances.max())
        return (lightest + 0.05) / (darkest + 0.05)
    }

    /// A pixel's relative luminance, as WCAG works it out.
    private static func luminance(_ pixel: Picture.Pixel) -> Double {
        let channels = [pixel.red, pixel.green, pixel.blue].map { channel in
            let encoded = Double(channel) / 255
            return encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    @Test("the Following tile", arguments: [UIUserInterfaceStyle.light, .dark])
    func followingTile(style: UIUserInterfaceStyle) throws {
        let tile = ActionTile(title: Text("Following"), mark: .icon("location.fill.viewfinder"), isProminent: true)
        // Each by itself, or one that can be read would stand in for the other.
        let icon = try Self.contrast(of: tile, in: style, rows: 0..<0.5)
        let word = try Self.contrast(of: tile, in: style, rows: 0.7..<1)
        #expect(icon >= Self.leastForGlyphs, "\(icon)")
        #expect(word >= Self.leastForText, "\(word)")
    }

    /// The tint only washes the material there, so white and the page's own
    /// color each fail in one of the appearances.
    @Test("a word on tinted glass below iOS 26", arguments: [UIUserInterfaceStyle.light, .dark])
    func earlierGlass(style: UIUserInterfaceStyle) throws {
        let glass = GlassSurface.regular.tint(.accentColor)
        let word = Text("Following")
            .foregroundStyle(GlassSurface.earlierInkOnAccent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { glass.earlierBackground(in: .rect) }
        let contrast = try Self.contrast(of: word, in: style)
        #expect(contrast >= Self.leastForText, "\(contrast)")
    }

    @Test("a stop's glyph on its place card", arguments: [UIUserInterfaceStyle.light, .dark])
    func stopBadge(style: UIUserInterfaceStyle) throws {
        let badge = TrailPlaceBadge(systemImage: "mappin", tint: .accentColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.accentColor)
        let contrast = try Self.contrast(of: badge, in: style)
        #expect(contrast >= Self.leastForGlyphs, "\(contrast)")
    }

    @Test("the tick on a photograph that is shared", arguments: [UIUserInterfaceStyle.light, .dark])
    func shareTick(style: UIUserInterfaceStyle) throws {
        let tick = CommunitySharePhotoStrip.glyph(for: .shared)
            .font(.title3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.accentColor)
        let contrast = try Self.contrast(of: tick, in: style)
        #expect(contrast >= Self.leastForGlyphs, "\(contrast)")
    }
}
