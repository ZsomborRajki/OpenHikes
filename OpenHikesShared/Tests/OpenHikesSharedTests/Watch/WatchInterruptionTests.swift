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

    /// With location turned off the refusal comes in the turn of the press, so
    /// the haptics see the panel that was there and the panel with the refusal.
    @Test(
        "every refused Continue is felt, the second for the same reason too, and nothing else is",
        arguments: [nil, WatchInterruption.anotherWorkout]
    )
    func refusedContinueIsFelt(interruption: WatchInterruption?) {
        let walk = Fixture.recording(of: [Fixture.fix(step: 0), Fixture.fix(step: 1)])
        let asked = WatchRecordingPhase.interrupted(walk, by: interruption)
        let first = WatchRecordingPhase.interrupted(
            walk, by: interruption, continueRefusal: WatchContinueRefusal("No location")
        )
        let second = WatchRecordingPhase.interrupted(
            walk, by: interruption, continueRefusal: WatchContinueRefusal("No location")
        )
        for before in [asked, .preparing] {
            #expect(HapticMoment.refusedContinue(from: before, to: first) == .walkFailed)
        }
        // `sensoryFeedback` asks only when the phase is another one.
        #expect(first != second)
        #expect(HapticMoment.refusedContinue(from: first, to: second) == .walkFailed)

        #expect(HapticMoment.refusedContinue(from: first, to: first) == nil)
        // The next press, and Discards: refused and taken.
        for after in [.preparing, asked, .idle] {
            #expect(HapticMoment.refusedContinue(from: first, to: after) == nil)
        }
    }

    /// The app can be killed as soon as its session has ended, and the next
    /// launch must then offer the walk the panel was showing.
    @Test("the walk handed over is on disk, and is the one the journal replays")
    func memoryAndJournalAgree() throws {
        try withRecorder { recorder in
            for step in 0...3 { try recorder.walk(to: step) }
            // All still waiting: too few, and too soon, for a batch.
            #expect(try recorder.journal.file.recover()?.accumulator.fixes.isEmpty == true)
            #expect(try recorder.handOverMatchingTheJournal().accumulator.fixes.count == 4)
            // Minutes after the last fix, as at a rest.
            try recorder.pause(at: Fixture.time(step: 40))
            #expect(try recorder.handOverMatchingTheJournal().lastRecordedAt == Fixture.time(step: 40))

            // Nothing is recorded between a resume and the next fix.
            try recorder.resume(at: Fixture.time(step: 50))
            #expect(try recorder.handOverMatchingTheJournal().lastRecordedAt == Fixture.time(step: 40))
            for step in 51...56 { try recorder.walk(to: step) }
            // Counted from a moment behind the last fix.
            try recorder.pause(since: Fixture.time(step: 53), decidedAt: Fixture.time(step: 60))
            #expect(try recorder.handOverMatchingTheJournal().lastRecordedAt == Fixture.time(step: 56))
        }
    }

    @Test("a recording that ends before its first fix leaves no walk and no journal")
    func endingBeforeTheFirstFixLeavesNothing() throws {
        try withRecorder { recorder in
            #expect(WatchInterruptedWalk(try recorder.handOverMatchingTheJournal()) == .nothingWalked)
            try recorder.journal.close()
            #expect(try recorder.journal.file.recover() == nil)
        }
    }

    @Test("a Continue that ends before its first fix leaves the walk ending where it had stopped")
    func refusedContinueKeepsTheEnd() throws {
        try withRecorder { recorder in
            for step in 0...4 { try recorder.walk(to: step) }
            let stopped = recorder.handOver()

            // By a relaunch, whose writer has written nothing yet.
            var relaunched = Recorder(continuing: stopped, in: recorder.journal.file, at: Fixture.time(step: 900))
            let again = try relaunched.handOverMatchingTheJournal()
            #expect(again.lastRecordedAt == Fixture.time(step: 4))
            #expect(again.sessionID != stopped.sessionID)
            var walk = try #require(again.finishedWalk())
            walk.sessionID = stopped.sessionID
            #expect(walk == stopped.finishedWalk())
        }
    }

    @Test("a walk the journal could not be given is offered whole, and says that it is not on disk")
    func refusedJournalLosesNothingInMemory() throws {
        try withRecorder { recorder in
            // Gone, so every write from here on is refused.
            try recorder.journal.file.remove()
            for step in 0...3 { try? recorder.walk(to: step) }
            #expect(throws: (any Error).self) { try recorder.pause(at: Fixture.time(step: 9)) }

            let recording = recorder.handOver()
            #expect(WatchInterruptedWalk(recording) == .offered(recording))
            #expect(!recording.isWhollyOnDisk)
            #expect(recording.finishedWalk()?.fixes.count == 4)
            #expect(recording.finishedWalk()?.endedAt == Fixture.time(step: 9))
        }
    }

    /// What `WatchRecorder` does to its accumulator and its journal.
    private struct Recorder {
        var header = Fixture.header
        var accumulator = WatchWalkAccumulator()
        var journal: WatchRecordingJournalWriter
        private var isPaused = false
        private var isAutoPaused = false

        init(file: WatchRecordingJournalFile) throws {
            journal = WatchRecordingJournalWriter(file: file)
            try journal.begin(header)
        }

        init(continuing recovered: WatchRecoveredRecording, in file: WatchRecordingJournalFile, at date: Date) {
            journal = WatchRecordingJournalWriter(file: file)
            accumulator = recovered.accumulator
            accumulator.pause()
            header.sessionID = journal.carryOn(recovered, paused: false, autoPaused: false, at: date)
        }

        mutating func handOver() -> WatchRecoveredRecording {
            journal.handOver(accumulator, under: header, wasPaused: isPaused, wasAutoPaused: isAutoPaused)
        }

        mutating func handOverMatchingTheJournal(
            sourceLocation: SourceLocation = #_sourceLocation
        ) throws -> WatchRecoveredRecording {
            let handed = handOver()
            #expect(try journal.file.recover() == handed, sourceLocation: sourceLocation)
            return handed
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
