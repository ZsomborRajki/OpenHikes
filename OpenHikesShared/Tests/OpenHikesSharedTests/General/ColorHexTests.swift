//
//  ColorHexTests.swift
//  OpenHikesSharedTests
//
//  Every target draws a hike in the colour `Color(hex:)` reads from its stored
//  tint. A wrong one is not a crash but a route in the wrong colour, which no
//  one reports. The way back, `hexRGBA`, is the app's alone, so the round trip
//  is in `RouteAppearanceTests`.
//

import Foundation
@testable import OpenHikesShared
import SwiftUI
import Testing

@Suite("Shared colour parsing")
struct ColorHexTests {
    /// The six-digit form the app writes for a fully opaque tint.
    @Test("six digits parse as the sRGB colour they name", arguments: [
        ("#FF0000", 1.0, 0.0, 0.0),
        ("#00FF00", 0.0, 1.0, 0.0),
        ("#0000FF", 0.0, 0.0, 1.0),
        ("#000000", 0.0, 0.0, 0.0),
        ("#FFFFFF", 1.0, 1.0, 1.0),
    ])
    func parsesSixDigits(hex: String, red: Double, green: Double, blue: Double) throws {
        let parsed = try #require(Color(hex: hex))
        #expect(parsed == Color(.sRGB, red: red, green: green, blue: blue, opacity: 1))
    }

    /// `Hike.randomTintHex` produces `#RRGGBBAA`, so the eight-digit form is
    /// the one the widget actually receives.
    @Test("eight digits carry their alpha through")
    func parsesEightDigits() throws {
        let parsed = try #require(Color(hex: "#34C75980"))
        #expect(
            parsed == Color(
                .sRGB,
                red: 0x34 / 255,
                green: 0xC7 / 255,
                blue: 0x59 / 255,
                opacity: 0x80 / 255
            )
        )
    }

    /// The app writes the leading `#`; a hand-edited store or a future writer
    /// might not.
    @Test("the leading hash is optional")
    func hashIsOptional() throws {
        let withHash = try #require(Color(hex: "#34C759"))
        let without = try #require(Color(hex: "34C759"))
        #expect(withHash == without)
    }

    @Test("surrounding whitespace is trimmed rather than refused", arguments: ["  #34C759\n", "  #34C759  "])
    func trimsWhitespace(hex: String) throws {
        let padded = try #require(Color(hex: hex))
        #expect(padded == Color(hex: "#34C759"))
    }

    /// A tint that cannot be parsed has to come back `nil`, so that whoever
    /// draws it can fall back, rather than resolving to some arbitrary colour.
    @Test("anything that is not six or eight hex digits is refused", arguments: [
        "",
        "#",
        "#FFF",
        "#FFFFF",
        "#FFFFFFF",
        "#FFFFFFFFF",
        "#GGGGGG",
        "not a colour",
        "#34C759 34C759",
    ])
    func refusesMalformed(hex: String) {
        #expect(Color(hex: hex) == nil)
    }

    /// The tint the widget ships in its own placeholder snapshot
    /// (`OpenWidget/TrailWidgetPlaceholder.swift`), which is the one string
    /// this parser is guaranteed to be handed on a fresh install — before any
    /// hike has been selected and before `SharedStore` holds anything.
    @Test("the widget's placeholder tint parses")
    func parsesWidgetPlaceholderTint() {
        #expect(Color(hex: "#34C759") != nil)
    }
}
