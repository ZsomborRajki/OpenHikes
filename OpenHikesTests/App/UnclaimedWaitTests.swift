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

    @Test("a clock put back takes nothing off the wait and adds nothing to it")
    func clockPutBack() throws {
        let wait = try UnclaimedWait.scratch()
        for day in [0.0, 7, 14, 21, 28] { _ = launch(wait, finding: ["a"], onDay: day) }

        #expect(launch(wait, finding: ["a"], onDay: -400).isEmpty)
        #expect(launch(wait, finding: ["a"], onDay: -399).isEmpty)
        #expect(launch(wait, finding: ["a"], onDay: -398) == ["a"])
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

    @Test("a record that cannot be written ends no wait")
    func unwritableRecordEndsNothing() {
        let wait = UnclaimedWait(file: Scratch.path().appending(path: "Unclaimed.json"))

        for launch in UnclaimedWait.launchesUntilOver() {
            #expect(wait.over(for: ["a"], at: launch).isEmpty)
        }
    }
}
