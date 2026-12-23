//
//  LengthFormatTests.swift
//  OpenHikesDataTests
//
//  Every suite here names its locale: read off the machine, a figure agrees
//  with whatever region the machine is set to.
//

import Foundation
import OpenHikesData
import Testing

@Suite("Length formatting")
struct LengthFormatTests {
    private static func length(_ meters: Double, _ identifier: String) -> String {
        HikeFormat.length(meters, locale: Locale(identifier: identifier))
    }

    private static func spokenLength(_ meters: Double, _ identifier: String) -> String {
        HikeFormat.spokenLength(meters, locale: Locale(identifier: identifier))
    }

    @Test("a length is in the units of the region's road signs", arguments: [
        ("de_DE", 850.0, "850 m"),
        ("de_DE", 4200.0, "4,2 km"),
        ("en_US", 4200.0, "2.6 mi"),
        ("en_GB", 4200.0, "2.6 mi"),
    ])
    func regionalUnits(identifier: String, meters: Double, expected: String) {
        #expect(Self.length(meters, identifier) == expected)
    }

    @Test("the spoken form is the same figure with its unit in words", arguments: [
        ("de_DE", 4200.0, "4,2 Kilometer"),
        ("en_US", 4200.0, "2.6 miles"),
        ("en_GB", 4200.0, "2.6 miles"),
    ])
    func spoken(identifier: String, meters: Double, expected: String) {
        #expect(Self.spokenLength(meters, identifier) == expected)
    }
}
