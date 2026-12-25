//
//  WatchInterruptionTests.swift
//  OpenHikesSharedTests
//
//  A watch recording whose workout session ended with nobody pressing Stop.
//  HealthKit's errors are its own, from the macOS SDK, so the code the package
//  spells out is the one HealthKit sends.
//

import Foundation
import HealthKit
@testable import OpenHikesShared
import Testing

@Suite("A watch recording that ended by itself")
struct WatchInterruptionTests {
    @Test("a second workout is named as the reason")
    func anotherWorkoutIsNamed() {
        let failure = HKError(.errorAnotherWorkoutSessionStarted)
        #expect(WatchInterruption(failure: failure) == .anotherWorkout)
    }

    @Test(
        "no other failure is blamed on another workout",
        arguments: [
            HKError.Code.unknownError,
            .errorHealthDataUnavailable,
            .errorAuthorizationDenied,
            .errorUserExitedWorkoutSession,
            .errorWorkoutActivityNotAllowed,
            .errorBackgroundWorkoutSessionNotAllowed,
        ]
    )
    func otherFailuresClaimNoCause(code: HKError.Code) {
        #expect(WatchInterruption(failure: HKError(code)) == .unexplained)
    }

    @Test("neither is another framework's error under the same number, nor an end without one")
    func noFailureClaimsNoCause() {
        let code = HKError.Code.errorAnotherWorkoutSessionStarted.rawValue
        #expect(WatchInterruption(failure: NSError(domain: NSCocoaErrorDomain, code: code)) == .unexplained)
        #expect(WatchInterruption(failure: nil) == .unexplained)
    }

    @Test("a walk is offered, and a recording with no leg walked is not")
    func onlyAWalkIsOffered() {
        let walk = Fixture.recording(of: [Fixture.fix(step: 0), Fixture.fix(step: 1)])
        #expect(WatchInterruptedWalk(walk) == .offered(walk))

        var arrivedAcrossAPause = Fixture.fix(step: 1)
        arrivedAcrossAPause.resumesAfterPause = true
        for fixes in [[], [Fixture.fix(step: 0)], [Fixture.fix(step: 0), arrivedAcrossAPause]] {
            #expect(WatchInterruptedWalk(Fixture.recording(of: fixes)) == .nothingWalked)
        }
    }

    @Test(
        "it feels like a failure, running or paused, and never like a kept hike",
        arguments: [WatchInterruption.anotherWorkout, .unexplained]
    )
    func endingByItselfIsAFailure(interruption: WatchInterruption) {
        let interrupted = HapticWalkState.interrupted(by: interruption)
        #expect(HapticMoment.walk(from: .running, to: interrupted) == .walkFailed)
        #expect(HapticMoment.walk(from: .paused, to: interrupted) == .walkFailed)
        // The answers to it: Continue, Save Hike and Discard.
        #expect(HapticMoment.walk(from: interrupted, to: .preparing) == .walkBegan)
        #expect(HapticMoment.walk(from: interrupted, to: .saving) == nil)
        #expect(HapticMoment.walk(from: interrupted, to: .idle) == nil)
    }

    @Test("a walk found at launch is not felt")
    func foundAtLaunchIsSilent() {
        #expect(HapticMoment.walk(from: .idle, to: .interrupted(by: nil)) == nil)
    }

    /// The app can be killed as soon as its session has ended, and the next
    /// launch must then offer the walk the panel was showing.
    @Test("the walk offered from memory is the one the journal replays")
    func memoryAndJournalAgree() throws {
        try withRecorder { recorder in
            for step in 0...4 { try recorder.walk(to: step) }
            try recorder.expectReplayMatches()
            // Minutes after the last fix, as at a rest.
            try recorder.pause(at: Fixture.time(step: 40))
            try recorder.expectReplayMatches()
            #expect(recorder.recording.lastRecordedAt == Fixture.time(step: 40))

            try recorder.resume(at: Fixture.time(step: 50))
            for step in 51...56 { try recorder.walk(to: step) }
            // Counted from a moment behind the last fix.
            try recorder.pause(since: Fixture.time(step: 53), decidedAt: Fixture.time(step: 60))
            try recorder.expectReplayMatches()
            #expect(recorder.recording.lastRecordedAt == Fixture.time(step: 56))
        }
    }

    @Test("a walk the journal could not be given is offered whole, up to its last moment")
    func refusedJournalLosesNothingInMemory() throws {
        try withRecorder { recorder in
            // Gone, so every write from here on is refused.
            try recorder.journal.file.remove()
            for step in 0...3 { try? recorder.walk(to: step) }
            #expect(throws: (any Error).self) { try recorder.pause(at: Fixture.time(step: 9)) }
            #expect(throws: (any Error).self) { try recorder.journal.flush() }

            let recording = recorder.recording
            #expect(WatchInterruptedWalk(recording) == .offered(recording))
            #expect(recording.finishedWalk()?.fixes.count == 4)
            #expect(recording.finishedWalk()?.endedAt == Fixture.time(step: 9))
        }
    }

    /// What `WatchRecorder` does to its accumulator and its journal.
    private struct Recorder {
        var accumulator = WatchWalkAccumulator()
        var journal: WatchRecordingJournalWriter
        private var isPaused = false
        private var isAutoPaused = false

        init(file: WatchRecordingJournalFile) throws {
            journal = WatchRecordingJournalWriter(file: file)
            try journal.begin(Fixture.header)
        }

        /// As `WatchRecorder.interrupt(_:by:)` hands it over.
        var recording: WatchRecoveredRecording {
            WatchRecoveredRecording(
                header: Fixture.header,
                accumulator: accumulator,
                wasPaused: isPaused,
                lastRecordedAt: journal.lastRecordedAt ?? .distantPast,
                wasAutoPaused: isAutoPaused
            )
        }

        mutating func walk(to step: Int) throws {
            Fixture.accept(Fixture.fix(step: step), into: &accumulator)
            try journal.record(.fix(try #require(accumulator.lastFix)), at: Fixture.time(step: step))
        }

        mutating func pause(at date: Date) throws {
            accumulator.pause()
            isPaused = true
            try journal.record(.paused(date), at: date)
        }

        mutating func pause(since date: Date, decidedAt now: Date) throws {
            accumulator.pause(since: date)
            isPaused = true
            isAutoPaused = true
            try journal.record(.autoPaused(date), at: now)
        }

        mutating func resume(at date: Date) throws {
            isPaused = false
            isAutoPaused = false
            try journal.record(.resumed(date), at: date)
        }

        mutating func expectReplayMatches(sourceLocation: SourceLocation = #_sourceLocation) throws {
            try journal.flush()
            #expect(try journal.file.recover() == recording, sourceLocation: sourceLocation)
        }
    }

    private func withRecorder(_ body: (inout Recorder) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WatchInterruptionTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = WatchRecordingJournalFile(url: directory.appendingPathComponent("recording.journal"))
        var recorder = try Recorder(file: file)
        try body(&recorder)
    }

    private enum Fixture {
        static let start = Date(timeIntervalSince1970: 1_700_000_000)
        static let header = WatchRecordingJournalHeader(sessionID: UUID(), startedAt: start, title: "Jenner")

        static func time(step: Int) -> Date { start.addingTimeInterval(Double(step) * 8) }

        static func fix(step: Int) -> WatchRecordedFix {
            WatchFixFixture.walkingNorth(step: step, at: time(step: step), elevation: 600 + Double(step) * 2)
        }

        static func accept(_ fix: WatchRecordedFix, into accumulator: inout WatchWalkAccumulator) {
            if fix.resumesAfterPause { accumulator.pause() }
            accumulator.accept(
                latitude: fix.latitude,
                longitude: fix.longitude,
                timestamp: fix.timestamp,
                horizontalAccuracy: fix.horizontalAccuracy,
                elevationMeters: fix.elevationMeters
            )
        }

        static func recording(of fixes: [WatchRecordedFix]) -> WatchRecoveredRecording {
            var accumulator = WatchWalkAccumulator()
            for fix in fixes { accept(fix, into: &accumulator) }
            return WatchRecoveredRecording(
                header: header,
                accumulator: accumulator,
                wasPaused: false,
                lastRecordedAt: fixes.last?.timestamp ?? start
            )
        }
    }
}
