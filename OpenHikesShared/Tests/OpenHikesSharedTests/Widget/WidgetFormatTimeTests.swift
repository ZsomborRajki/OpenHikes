//
//  WidgetFormatTimeTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Times, drawn and spoken")
struct WidgetFormatTimeTests {
    /// As `Text(timerInterval:)` draws the running one.
    @Test("a stopped clock has an hour field only from the first hour", arguments: [
        (0, "0:00"), (5, "0:05"), (312, "5:12"), (2832, "47:12"), (3599.4, "59:59"), (3599.6, "1:00:00"),
        (3792, "1:03:12"), (36_000, "10:00:00"),
    ])
    func stoppedClock(seconds: TimeInterval, face: String) {
        #expect(WidgetFormat.duration(seconds: seconds) == face)
    }

    @Test("a stopped clock is spoken in words, in the reader's language", arguments: [
        ("en", "1 hour, 3 minutes, 12 seconds"),
        ("de", "1 Stunde, 3 Minuten und 12 Sekunden"),
        ("pl", "1 godzina, 3 minuty i 12 sekund"),
        ("ja", "1時間 3分 12秒"),
    ])
    func spokenClock(language: String, words: String) {
        #expect(WidgetFormat.spokenDuration(seconds: 3792, locale: Locale(identifier: language)) == words)
    }

    @Test("a stopped clock names only the units it has")
    func spokenClockLeavesOutZeroes() {
        let english = Locale(identifier: "en")
        #expect(WidgetFormat.spokenDuration(seconds: 2700, locale: english) == "45 minutes")
        #expect(WidgetFormat.spokenDuration(seconds: 0, locale: english) == "0 seconds")
        #expect(WidgetFormat.spokenDuration(seconds: -5, locale: english) == "0 seconds")
    }

    @Test("a time left and a time walked are drawn short and spoken in words")
    func timesAreSpokenInWords() {
        #expect(TrailWidgetMetric.timeLeft(seconds: 4200)?.value == WidgetFormat.timeLeft(seconds: 4200))
        #expect(
            TrailWidgetMetric.timeLeft(seconds: 4200)?.spokenValue
                == WidgetFormat.timeLeft(seconds: 4200, width: .wide)
        )
        #expect(TrailWidgetMetric.elapsed(seconds: 4200)?.value == WidgetFormat.elapsed(seconds: 4200))
        #expect(
            TrailWidgetMetric.elapsed(seconds: 4200)?.spokenValue
                == WidgetFormat.elapsed(seconds: 4200, width: .wide)
        )
    }
}
