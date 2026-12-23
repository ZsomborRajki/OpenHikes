//
//  TrailBreakdownPercentTests.swift
//  OpenHikesTests
//
//  How a surface's or a difficulty's share is written.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Trail breakdown percentages")
struct TrailBreakdownPercentTests {
    private static func text(_ fraction: Double, in locale: String) -> String {
        fraction.formatted(TrailBreakdownMetrics.percentStyle.locale(Locale(identifier: locale)))
    }

    /// German and French write a no-break space before the sign.
    @Test("a share is a whole percent, its sign where the language puts it")
    func signFollowsTheLanguage() {
        #expect(Self.text(0.624, in: "en_US") == "62%")
        #expect(Self.text(0.624, in: "de_DE") == "62\u{00A0}%")
        #expect(Self.text(0.624, in: "fr_FR") == "62\u{00A0}%")
        #expect(Self.text(1, in: "de_DE") == "100\u{00A0}%")
    }

    /// One twenty-metre sample in eight is an exact 12.5%.
    @Test("two shares that end in an exact half still add up to a hundred")
    func anExactHalfRoundsToEven() {
        #expect(Self.text(0.125, in: "en_US") == "12%")
        #expect(Self.text(0.875, in: "en_US") == "88%")
    }
}
