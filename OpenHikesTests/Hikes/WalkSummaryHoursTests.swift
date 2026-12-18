//
//  WalkSummaryHoursTests.swift
//  OpenHikesTests
//
//  The hours under a walk summary's date. The date over them is the day the
//  walk began, so a walk that ended on another day has to say so: two times
//  alone would read as a walk of an hour or two.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Walk summary hours")
struct WalkSummaryHoursTests {
    private static let locale = Locale(identifier: "en_GB")
    private static let zone = TimeZone(identifier: "Europe/Vienna") ?? .gmt
    /// 14 June 2026, 08:12 in Vienna.
    private static let start = Date(timeIntervalSince1970: 1_781_417_520)

    private static func hours(endingAfter seconds: TimeInterval) -> String {
        WalkSummaryView.hours(
            from: start,
            to: start.addingTimeInterval(seconds),
            locale: locale,
            timeZone: zone
        )
    }

    @Test("a walk within one day reads as its two times")
    func oneDayIsTwoTimes() {
        let hours = Self.hours(endingAfter: 2 * 3600 + 32 * 60)

        #expect(hours.contains("08:12"))
        #expect(hours.contains("10:44"))
        #expect(!hours.contains("Jun"), "the date is the heading's: \(hours)")
    }

    @Test("a walk that ended on another day says which")
    func twoDaysNameTheirDays() {
        let hours = Self.hours(endingAfter: 26 * 3600)

        #expect(hours.contains("14 Jun"), "got \(hours)")
        #expect(hours.contains("15 Jun"), "got \(hours)")
        #expect(hours.contains("08:12"))
        #expect(hours.contains("10:12"))
    }

    @Test("a walk whose clock was put back reads as the time it began")
    func anEndBeforeTheStartIsTheStartAlone() {
        #expect(Self.hours(endingAfter: -600) == "08:12")
        #expect(Self.hours(endingAfter: 0) == "08:12")
    }
}
