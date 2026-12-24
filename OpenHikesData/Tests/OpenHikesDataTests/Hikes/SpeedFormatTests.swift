//
//  SpeedFormatTests.swift
//  OpenHikesDataTests
//
//  The locale is always named, never `Locale.current`: an assertion that reads
//  the machine's own region agrees with whatever the machine is set to.
//

import Foundation
@testable import OpenHikesData
import Testing

@Suite("Speed formatting")
struct SpeedFormatTests {
    private static func speed(_ metersPerSecond: Double, _ identifier: String) -> String {
        HikeFormat.speed(
            metersPerSecond,
            locale: Locale(identifier: identifier)
        )
    }

    /// Whole strings, so that a change to the unit, the rounding or the
    /// separator fails.
    @Test("a US reader is given miles per hour", arguments: [
        (10.0, "22.4 mph"),
        (1.0, "2.2 mph"),
        (1.3888888, "3.1 mph"),
    ])
    func americanEnglish(metersPerSecond: Double, expected: String) {
        #expect(Self.speed(metersPerSecond, "en_US") == expected)
    }

    @Test("a UK reader is given miles per hour too", arguments: [
        (10.0, "22.4 mph"),
        (1.3888888, "3.1 mph"),
    ])
    func britishEnglish(metersPerSecond: Double, expected: String) {
        #expect(Self.speed(metersPerSecond, "en_GB") == expected)
    }

    @Test("a metric reader is given kilometres per hour", arguments: [
        ("de_DE", 10.0, "36,0 km/h"),
        ("de_DE", 1.0, "3,6 km/h"),
        ("de_DE", 1.3888888, "5,0 km/h"),
        ("ja_JP", 10.0, "36.0 km/h"),
        ("ja_JP", 1.3888888, "5.0 km/h"),
    ])
    func metricRegions(identifier: String, metersPerSecond: Double, expected: String) {
        #expect(Self.speed(metersPerSecond, identifier) == expected)
    }

    @Test("the spoken form is the same figure with its unit in words", arguments: [
        ("en_US", "3.1 miles per hour"),
        ("en_GB", "3.1 miles per hour"),
        ("de_DE", "5,0 Kilometer pro Stunde"),
    ])
    func spoken(identifier: String, expected: String) {
        #expect(HikeFormat.spokenSpeed(1.3888888, locale: Locale(identifier: identifier)) == expected)
    }

    /// Whether a region wants miles is not this suite's to decide: only that
    /// the two rows give one answer.
    @Test(
        "speed follows the same system the distance row does",
        arguments: ["en_US", "en_GB", "de_DE", "ja_JP", "en_LR", "my_MM"]
    )
    func agreesWithTheDistanceRow(identifier: String) {
        let locale = Locale(identifier: identifier)
        let distance = Measurement(value: 5000, unit: UnitLength.meters)
            .formatted(
                .measurement(width: .abbreviated, usage: .road).locale(locale)
            )
        let speed = Self.speed(1.3888888, identifier)

        #expect(
            distance.contains("mi") == speed.contains("mph"),
            "\(identifier) drew \"\(distance)\" beside \"\(speed)\""
        )
    }

    /// Without an explicit number style the measurement rounds to whole units.
    @Test("one decimal survives the conversion", arguments: [
        "en_US", "en_GB", "de_DE", "ja_JP",
    ])
    func keepsOneDecimal(identifier: String) throws {
        let text = Self.speed(1.3888888, identifier)
        let separator = try #require(Locale(identifier: identifier).decimalSeparator)
        let digits = try #require(text.split(separator: " ").first)
        let fraction = digits.components(separatedBy: separator).dropFirst().first

        #expect(fraction == "0" || fraction == "1", "expected one fraction digit in \"\(text)\"")
    }

    @Test("a region with imperial units and metric roads is given km/h", arguments: [
        ("en_LR", 1.3888888, "5.0 km/h"),
        ("my_MM", 1.3888888, "၅.၀ km/h"),
    ])
    func imperialSystemMetricRoads(identifier: String, metersPerSecond: Double, expected: String) {
        #expect(Locale(identifier: identifier).measurementSystem != .metric)
        #expect(Self.speed(metersPerSecond, identifier) == expected)
    }
}
