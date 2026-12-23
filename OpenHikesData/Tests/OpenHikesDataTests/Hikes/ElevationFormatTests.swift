//
//  ElevationFormatTests.swift
//  OpenHikesDataTests
//
//  The locale is always named, never `Locale.current`: an assertion that reads
//  the machine's own region agrees with whatever the machine is set to.
//

import Foundation
@testable import OpenHikesData
import OpenHikesShared
import Testing

@Suite("Elevation formatting")
struct ElevationFormatTests {
    private static func elevation(_ meters: Double, _ identifier: String) -> String {
        HikeFormat.elevation(
            meters,
            locale: Locale(identifier: identifier)
        )
    }

    /// Whole strings, so that a change to the unit, the rounding or the
    /// grouping separator fails.
    @Test("a US reader is given feet", arguments: [
        (1250.0, "4,101 ft"),
        (535.0, "1,755 ft"),
        (217.4382, "713 ft"),
    ])
    func americanEnglish(meters: Double, expected: String) {
        #expect(Self.elevation(meters, "en_US") == expected)
    }

    @Test("a UK reader is given feet too", arguments: [
        (1250.0, "4,101 ft"),
        (217.4382, "713 ft"),
    ])
    func britishEnglish(meters: Double, expected: String) {
        #expect(Self.elevation(meters, "en_GB") == expected)
    }

    @Test("a metric reader is given metres", arguments: [
        ("de_DE", 1250.0, "1.250 m"),
        ("de_DE", 217.4382, "217 m"),
        ("ja_JP", 1250.0, "1,250 m"),
        ("ja_JP", 535.0, "535 m"),
    ])
    func metricRegions(identifier: String, meters: Double, expected: String) {
        #expect(Self.elevation(meters, identifier) == expected)
    }

    /// Whether a region wants feet is not this suite's to decide: only that the
    /// two rows give one answer.
    @Test(
        "elevation follows the same system the distance row does",
        arguments: ["en_US", "en_GB", "de_DE", "ja_JP", "en_LR", "my_MM"]
    )
    func agreesWithTheDistanceRow(identifier: String) {
        let locale = Locale(identifier: identifier)
        let distance = Measurement(value: 5000, unit: UnitLength.meters)
            .formatted(
                .measurement(width: .abbreviated, usage: .road).locale(locale)
            )
        let elevation = Self.elevation(1250, identifier)

        #expect(
            distance.contains("mi") == elevation.contains("ft"),
            "\(identifier) drew \"\(distance)\" beside \"\(elevation)\""
        )
    }

    @Test(
        "the app and the widget agree about the same height",
        arguments: ["en_US", "en_GB", "de_DE", "ja_JP", "en_LR", "my_MM"]
    )
    func agreesWithTheWidget(identifier: String) {
        let locale = Locale(identifier: identifier)
        for meters in [0.0, 1.0, 217.4382, 535.0, 1250.0] {
            #expect(
                Self.elevation(meters, identifier)
                    == WidgetFormat.elevation(meters: meters, locale: locale),
                "\(identifier) disagreed about \(meters) m"
            )
        }
    }

    @Test("a tall summit stays in the base unit", arguments: [
        "en_US", "en_GB", "de_DE", "ja_JP", "en_LR", "my_MM",
    ])
    func staysInTheBaseUnit(identifier: String) {
        let text = Self.elevation(8848, identifier)
        #expect(!text.contains("km"))
        #expect(!text.contains("mi"))
    }

    @Test("heights at and below zero are still heights", arguments: [
        ("en_US", 0.0, "0 ft"),
        ("de_DE", 0.0, "0 m"),
        ("de_DE", -3.0, "-3 m"),
    ])
    func atOrBelowSeaLevel(identifier: String, meters: Double, expected: String) {
        #expect(Self.elevation(meters, identifier) == expected)
    }

    /// A route carrying a height that isn't a number has a non-finite total.
    @Test("a height that isn't a number reads as absent", arguments: [
        Double.infinity, -.infinity, .nan,
    ])
    func nonFiniteElevation(value: Double) {
        #expect(Self.elevation(value, "en_US") == "—")
        #expect(Self.elevation(value, "de_DE") == "—")
    }

    @Test("the spoken form keeps the region's unit", arguments: [
        ("en_US", 535.0, "1,755 feet"),
        ("de_DE", 535.0, "535 Meter"),
    ])
    func spoken(identifier: String, meters: Double, expected: String) {
        #expect(
            HikeFormat.spokenElevation(
                meters,
                locale: Locale(identifier: identifier)
            ) == expected
        )
    }

    /// Two of the eighteen locales whose measurement system is imperial and
    /// whose roads are signed in kilometres
    /// (``WidgetFormat/prefersImperialRoadUnits(in:)``).
    @Test("a region with imperial units and metric roads is given metres", arguments: [
        ("en_LR", 1250.0, "1,250 m"),
        ("en_LR", 535.0, "535 m"),
        ("my_MM", 1250.0, "၁,၂၅၀ m"),
        ("my_MM", 535.0, "၅၃၅ m"),
    ])
    func imperialSystemMetricRoads(identifier: String, meters: Double, expected: String) {
        #expect(Locale(identifier: identifier).measurementSystem != .metric)
        #expect(Self.elevation(meters, identifier) == expected)
    }

    @Test("a spoken height that isn't a number reads as absent")
    func spokenNonFinite() {
        #expect(
            HikeFormat.spokenElevation(
                .nan,
                locale: Locale(identifier: "en_US")
            ) == "—"
        )
    }
}
