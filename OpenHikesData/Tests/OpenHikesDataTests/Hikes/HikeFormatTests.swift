//
//  HikeFormatTests.swift
//  OpenHikesDataTests
//

import Foundation
import OpenHikesData
import Testing

@Suite("Stat formatting")
struct HikeFormatTests {
    /// Under an hour the interesting unit is seconds; over it, nobody wants
    /// to read "72 min 13 sec".
    @Test("duration switches units at the hour mark")
    func duration() {
        let short = HikeFormat.duration(90)
        #expect(short.contains("1"))
        #expect(!short.lowercased().contains("h"))

        let long = HikeFormat.duration(3600 + 25 * 60)
        #expect(long.lowercased().contains("h"))
        #expect(long.contains("25"))
    }

    /// The style is picked on the interval the style will round to, so the last
    /// half second of an hour reads as the hour rather than "60m".
    @Test("no duration just under an hour prints as 60 minutes", arguments: [3599.4, 3599.5, 3599.6, 3600, 3600.6])
    func durationAtTheHour(seconds: TimeInterval) {
        #expect(!HikeFormat.duration(seconds).contains("60m"))
        #expect(!HikeFormat.spokenDuration(seconds).contains("60"))
    }
}
