//
//  VectorTilePaletteTests.swift
//  OpenHikesTests
//
//  A palette says what each of the style's colors is on the picture: Carto's
//  own changes none, and another's translates one by what it is put down as,
//  by its tables first and its rule after them, and keeps a see-through color
//  as see-through as it was. A pattern's picture is translated a color at a
//  time and kept.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Synchronization
import Testing

@Suite("Vector tile palette")
struct VectorTilePaletteTests {
    /// White is a surface's gray and anything else's near-black, one blue has
    /// a counterpart whatever it is, and the rule turns any other color into
    /// its complement.
    private let palette = VectorTilePalette(
        name: "test",
        isDark: true,
        shared: [("#FFFFFF", "#101010"), ("#112233", "#445566"), ("not a color", "#000000")],
        roles: [.surface: [("#FFFFFF", "#404040")], .pattern: [("#00FF00", "#008800")]],
        patterns: KeptPatterns(),
        otherwise: { rgb, _ in rgb ^ 0xFFFFFF }
    )

    private func color(_ hex: String, alpha: CGFloat = 1) -> CGColor {
        VectorTileStyle.color(hex, alpha: alpha)
    }

    private func rgb(_ color: CGColor) -> UInt32? {
        VectorTilePalette.components(of: color)?.rgb
    }

    @Test("Carto's palette hands every color back as it is", arguments: VectorTilePalette.Role.allCases)
    func cartoChangesNothing(role: VectorTilePalette.Role) {
        let salmon = color("#FA8072", alpha: 0.4)
        #expect(VectorTilePalette.carto.color(salmon, as: role) === salmon)
        #expect(VectorTilePalette.carto.isCarto)
        #expect(!VectorTilePalette.carto.isDark)
        #expect(VectorTilePalette.carto.names(salmon, as: role))
    }

    @Test("a role's own color for one of Carto's wins, and every other role takes the shared one")
    func rolesComeFirst() {
        #expect(rgb(palette.color(color("#FFFFFF"), as: .surface)) == 0x404040)
        for role in VectorTilePalette.Role.allCases where role != .surface {
            #expect(rgb(palette.color(color("#FFFFFF"), as: role)) == 0x101010, "\(role)")
        }
        #expect(rgb(palette.color(color("#112233"), as: .surface)) == 0x445566)
    }

    @Test("a color no table names is the rule's, and is not named")
    func ruleComesLast() {
        let orange = color("#FF8000")
        #expect(rgb(palette.color(orange, as: .line)) == 0x007FFF)
        #expect(!palette.names(orange, as: .line))
        #expect(palette.names(color("#112233"), as: .line))
        #expect(palette.names(color("#FFFFFF"), as: .surface))
        #expect(!palette.isCarto)
    }

    @Test("an entry that is not a color is left out, rather than naming black")
    func malformedEntriesAreLeftOut() {
        #expect(VectorTilePalette.rgb(hex: "not a color") == nil)
        #expect(VectorTilePalette.rgb(hex: "#12345") == nil)
        #expect(VectorTilePalette.rgb(hex: "112233") == nil)
        #expect(VectorTilePalette.rgb(hex: "#112233") == 0x112233)
        // Black is not named by the malformed entry's right-hand side.
        #expect(rgb(palette.color(color("#000000"), as: .text)) == 0xFFFFFF)
    }

    @Test("a see-through color is translated and stays as see-through", arguments: [0.4, 0.9])
    func alphaIsKept(alpha: Double) throws {
        let translated = palette.color(color("#FFFFFF", alpha: CGFloat(alpha)), as: .halo)
        let components = try #require(VectorTilePalette.components(of: translated))
        #expect(components.rgb == 0x101010)
        #expect(components.alpha.isApproximatelyEqual(to: CGFloat(alpha), absoluteTolerance: 0.001))
    }

    @Test("a gray is read as the color it is, and a color in neither space is left alone")
    func otherColorSpaces() throws {
        let white = CGColor(gray: 1, alpha: 1)
        #expect(rgb(palette.color(white, as: .line)) == 0x101010)
        let space = try #require(CGColorSpace(name: CGColorSpace.genericCMYK))
        let ink = try #require(CGColor(colorSpace: space, components: [0, 0, 0, 1, 1]))
        #expect(palette.color(ink, as: .line) === ink)
    }

    @Test("the same color asked for twice is the same object, made once")
    func colorsAreKept() {
        let first = palette.color(color("#112233"), as: .fill)
        #expect(palette.color(color("#112233"), as: .fill) === first)
    }

    @Test("palettes are told apart by name")
    func identity() {
        #expect(VectorTilePalette.carto == .carto)
        #expect(VectorTilePalette.dark != .carto)
        #expect(palette != .dark)
        #expect(Set([VectorTilePalette.carto, .dark, .dark]).count == 2)
    }

    // MARK: Patterns

    @Test("a pattern is drawn in the palette's colors, as see-through at each pixel as it was, and kept")
    func patternsAreTranslated() throws {
        // Half the picture solid green, a quarter the shared blue half
        // see-through, and the rest clear.
        let icons = PatternStub(picture: try PatternStub.picture(rows: [
            (0x00FF00, 255), (0x00FF00, 255), (0x112233, 128), (0x000000, 0),
        ]))
        let drawn = try #require(palette.pattern("carto-pattern-test", unit: 2, from: icons))
        let pixels = try PatternStub.pixels(of: drawn)

        #expect(pixels[0] == PatternStub.Pixel(rgb: 0x008800, alpha: 255), "the pattern's own table first")
        #expect(pixels[2].alpha == 128)
        // A color read back off see-through pixels is a rounding off the one
        // it was drawn in, and still takes that one's counterpart.
        #expect(PatternStub.distance(pixels[2].rgb, 0x445566) <= 2)
        #expect(pixels[3].alpha == 0)

        #expect(palette.pattern("carto-pattern-test", unit: 2, from: icons) === drawn, "the translated picture is kept")
        #expect(icons.asked == 1)
        _ = palette.pattern("carto-pattern-test", unit: 1, from: icons)
        #expect(icons.asked == 2, "each size is its own picture")
    }

    @Test("Carto's palette draws the pattern as the catalog has it, and no palette draws one that is missing")
    func patternsPassThrough() throws {
        let icons = PatternStub(picture: try PatternStub.picture(rows: [(0x00FF00, 255)]))
        #expect(VectorTilePalette.carto.pattern("carto-pattern-test", unit: 2, from: icons) === icons.picture)
        let none = PatternStub(picture: nil)
        #expect(palette.pattern("carto-pattern-none", unit: 2, from: none) == nil)
        #expect(VectorTilePalette.carto.pattern("carto-pattern-none", unit: 2, from: none) == nil)
    }

    @Test("a palette that changes none of a pattern's colors draws the catalog's own picture, read once")
    func unchangedPatternsAreTheCatalogs() throws {
        let icons = PatternStub(picture: try PatternStub.picture(rows: [(0x00FF00, 255), (0x112233, 128)]))
        let unchanged = VectorTilePalette(
            name: "unchanged",
            isDark: false,
            shared: [],
            patterns: KeptPatterns(),
            otherwise: { rgb, _ in rgb }
        )
        for _ in 0..<2 {
            #expect(unchanged.pattern("carto-pattern-unchanged", unit: 2, from: icons) === icons.picture)
        }
        #expect(icons.asked == 1, "the picture is kept, and its pixels are not read again")
    }

    // A tie left to a dictionary's order can come out right by luck, so each of
    // these has thousands of ways to come out wrong.

    @Test("a pattern's color as near to several of a table's is always drawn as the lowest of them")
    func equallyNearColorsTakeTheLowest() throws {
        let grays: [UInt32] = [0x202020, 0x606060, 0xA0A0A0, 0xE0E0E0]
        // Seventeen for each gray, all eight from it in red and no further in
        // blue, and each drawn as its complement.
        let near = grays.flatMap { gray in (0...16).map { gray - 0x080008 + $0 } }
        let tied = VectorTilePalette(
            name: "tied",
            isDark: true,
            shared: near.map { (String(format: "#%06X", $0), String(format: "#%06X", $0 ^ 0xFFFFFF)) },
            otherwise: { _, _ in 0 }
        )
        let icons = PatternStub(picture: try PatternStub.picture(rows: grays.map { ($0, 255) }))
        let drawn = try #require(tied.pattern("carto-pattern-tied", unit: 2, from: icons))
        let expected = grays.map { ($0 - 0x080008) ^ 0xFFFFFF }
        #expect(try PatternStub.pixels(of: drawn).map(\.rgb) == expected)
    }

    @Test("of a pattern's equally common colors the lowest four are always kept, the lowest of all first")
    func equallyCommonColorsKeepTheLowest() throws {
        let lowest: [UInt32] = [0x000000, 0x000040, 0x000080, 0x0000C0]
        // As far from one of those four as from another, so drawn as the first.
        let others: [UInt32] = (0..<12).map { 0xF00000 | $0 << 4 }
        let icons = PatternStub(picture: try PatternStub.picture(rows: (others + lowest).map { ($0, 255) }))
        let drawn = try #require(palette.pattern("carto-pattern-tied", unit: 2, from: icons))
        let expected = others.map { _ in 0xFFFFFF } + lowest.map { $0 ^ 0xFFFFFF }
        #expect(try PatternStub.pixels(of: drawn).map(\.rgb) == expected)
    }
}

// swiftlint:disable legacy_objc_type
/// Keeps every pattern it is given, however short of memory the machine is.
nonisolated private final class KeptPatterns: VectorTilePalette.PatternCache {
    private var pictures: [NSString: CGImage] = [:]

    override func object(forKey key: NSString) -> CGImage? { pictures[key] }

    override func setObject(_ picture: CGImage, forKey key: NSString, cost: Int) {
        pictures[key] = picture
    }
}
// swiftlint:enable legacy_objc_type

/// A catalog of one pattern, which counts how often it is asked for.
nonisolated private final class PatternStub: VectorTileIconDrawing, Sendable {
    struct Pixel: Equatable {
        let rgb: UInt32
        let alpha: UInt8
    }

    let picture: CGImage?
    private let count = Mutex(0)

    var asked: Int { count.withLock { $0 } }

    init(picture: CGImage?) {
        self.picture = picture
    }

    func image(asset: String, fill: CGColor?, size: CGSize) -> CGImage? { nil }

    func pattern(asset: String, unit: CGFloat) -> CGImage? {
        count.withLock { $0 += 1 }
        return picture
    }

    private static let side = 8

    /// A picture of as many bands as `rows`, top first, each one color at one
    /// opacity.
    static func picture(rows: [(rgb: UInt32, alpha: UInt8)]) throws -> CGImage {
        let height = rows.count * side
        let context = try VectorTileFixture.canvas(width: side, height: height)
        for (index, row) in rows.enumerated() {
            let color = VectorTilePalette.color(rgb: row.rgb).copy(alpha: CGFloat(row.alpha) / 255)
            context.setFillColor(color ?? VectorTilePalette.color(rgb: row.rgb))
            // Core Graphics' rows run up.
            context.fill(CGRect(x: 0, y: height - (index + 1) * side, width: side, height: side))
        }
        return try #require(context.makeImage())
    }

    /// The middle pixel of each band of `image`, top first, its color with
    /// the opacity divided back out.
    static func pixels(of image: CGImage) throws -> [Pixel] {
        let bytes = try VectorTileFixture.rgba(of: image)
        return stride(from: side / 2, to: image.height, by: side).map { row in
            let offset = (row * image.width + image.width / 2) * 4
            let alpha = Int(bytes[offset + 3])
            let channel = { (index: Int) in
                UInt32(alpha == 0 ? 0 : min(Int(bytes[offset + index]) * 255 / alpha, 255))
            }
            return Pixel(rgb: channel(0) << 16 | channel(1) << 8 | channel(2), alpha: bytes[offset + 3])
        }
    }

    static func distance(_ lhs: UInt32, _ rhs: UInt32) -> Int {
        [16, 8, 0].map { abs(Int((lhs >> $0) & 0xFF) - Int((rhs >> $0) & 0xFF)) }.max() ?? 0
    }
}
