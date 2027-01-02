//
//  UnclaimedWaitTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import Testing

nonisolated extension UnclaimedWait {
    /// Launches as far apart as one can count for. The wait is over at the last
    /// of them, and not before.
    static func launchesUntilOver(from first: Date = Date(timeIntervalSinceReferenceDate: 0)) -> [Date] {
        (0...Int((beforeDeleting / longestStep).rounded(.up))).map { index in
            first.addingTimeInterval(Double(index) * longestStep)
        }
    }

    /// Puts all of the wait of each of `ids` behind it but the last step.
    func passAlmost(for ids: UUID...) {
        for launch in Self.launchesUntilOver(from: .now - 2 * Self.beforeDeleting).dropLast() {
            _ = over(for: Set(ids.map(\.uuidString)), at: launch)
        }
    }

    /// A wait of a test's own, which has seen nothing yet.
    static func scratch() throws -> Self {
        Self(file: try Scratch.folder().appending(path: "Unclaimed.json"))
    }
}

@Suite("The wait before a launch sweep deletes")
struct UnclaimedWaitTests {
    private static let secondsPerDay: TimeInterval = 24 * 60 * 60

    /// Each launch is a new value on the same file, as in the app.
    private func launch(_ wait: UnclaimedWait, finding names: Set<String>, onDay day: Double) -> Set<String> {
        UnclaimedWait(file: wait.file)
            .over(for: names, at: Date(timeIntervalSinceReferenceDate: day * Self.secondsPerDay))
    }

    @Test("what is found unclaimed at every launch may go after thirty days, and not before")
    func overAfterThirtyDays() throws {
        let wait = try UnclaimedWait.scratch()

        for day in 0..<30 {
            #expect(launch(wait, finding: ["a"], onDay: Double(day)).isEmpty)
        }
        #expect(launch(wait, finding: ["a", "new"], onDay: 30) == ["a"])
        #expect(launch(wait, finding: ["a", "new"], onDay: 31).isEmpty, "and is waited for afresh")
    }

    @Test("one claim in between starts the wait over", arguments: [Set<String>(), ["b"]])
    func claimedAgainStartsOver(others: Set<String>) throws {
        let wait = try UnclaimedWait.scratch()

        for day in 0..<30 { _ = launch(wait, finding: ["a"], onDay: Double(day)) }
        #expect(launch(wait, finding: others, onDay: 30).isEmpty)

        for day in 31..<61 {
            #expect(!launch(wait, finding: ["a"], onDay: Double(day)).contains("a"))
        }
        #expect(launch(wait, finding: ["a"], onDay: 61).contains("a"))
    }

    /// A hiker who signed out in autumn and in again in spring: the launch that
    /// ends the winter finds no hike yet either.
    @Test("the launch that ends a long absence does not end the wait")
    func longAbsenceCountsForAWeek() throws {
        let wait = try UnclaimedWait.scratch()
        _ = launch(wait, finding: ["a"], onDay: 0)

        for day in [180.0, 187, 194, 201] {
            #expect(launch(wait, finding: ["a"], onDay: day).isEmpty)
        }
        #expect(launch(wait, finding: ["a"], onDay: 208) == ["a"])
    }

    /// Twenty-eight days waited, a launch with the clock a week behind, and one
    /// with it right again: the week between those two was counted already.
    @Test("a clock put back starts the wait over")
    func clockPutBack() throws {
        let wait = try UnclaimedWait.scratch()

        for day in [0.0, 7, 14, 21, 28, 21, 28, 35, 42, 49] {
            #expect(launch(wait, finding: ["a"], onDay: day).isEmpty)
        }
        #expect(launch(wait, finding: ["a"], onDay: 56) == ["a"])
    }

    @Test("a record that cannot be read starts the wait over")
    func unreadableRecordStartsOver() throws {
        let wait = try UnclaimedWait.scratch()
        for day in 0..<30 { _ = launch(wait, finding: ["a"], onDay: Double(day)) }
        try Data("not a record".utf8).write(to: wait.file)

        for day in 30..<60 {
            #expect(launch(wait, finding: ["a"], onDay: Double(day)).isEmpty)
        }
        #expect(launch(wait, finding: ["a"], onDay: 60) == ["a"])
    }

    /// No JSON holds an infinite date, so that launch's record is not written.
    /// The one before it is no use any more: it still names what was claimed.
    @Test("a record that cannot be written ends no wait, and starts every one over")
    func unwritableRecordStartsOver() throws {
        let wait = try UnclaimedWait.scratch()
        for day in [0.0, 7, 14, 21, 28] { _ = launch(wait, finding: ["claimed", "other"], onDay: day) }

        #expect(launch(wait, finding: ["other", "new"], onDay: .infinity).isEmpty)

        for day in [30.0, 37, 44, 51, 58] {
            #expect(launch(wait, finding: ["claimed", "other"], onDay: day).isEmpty)
        }
        #expect(launch(wait, finding: ["claimed", "other"], onDay: 65) == ["claimed", "other"])
    }
}
