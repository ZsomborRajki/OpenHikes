//
//  WatchRecordingClockTests.swift
//  OpenHikesSharedTests
//
//  When a watch recording's clock starts, the way `WatchRecorder` starts it:
//  the prompts first, the clock after, and the walk measured through the
//  window it opened. The recorder itself has no test bundle to be driven
//  from — see the repository instructions on the watch.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch recording clock")
struct WatchRecordingClockTests {
    @Test("A prompt answered late starts the walk at the answer, not at the tap")
    func aLateAnswerStartsTheWalk() async throws {
        let clock = Clock(at: Fixture.tap)
        let started = await WatchRecordingClock.starting(
            after: {
                // The first recording: the hiker reads the location prompt
                // and then the Health one for three minutes in all.
                clock.advance(by: 180)
                return true
            },
            now: clock.read
        )
        let recording = try #require(started)
        let granted = Fixture.tap.addingTimeInterval(180)

        #expect(recording.startedAt == granted)
        #expect(recording.window.opensAt == granted)
        // A fix the following feed took while the prompt was up is not the
        // walk's first.
        #expect(!recording.window.admits(Fixture.tap.addingTimeInterval(60)))

        // Ten minutes of walking from the answer. The phone dates the hike
        // and starts its Health workout at the walk's start, so the walk
        // lasts those ten minutes and not the three before them.
        var walk = WatchWalkAccumulator()
        Fixture.walk(from: 60, to: 780, into: &walk, through: recording.window)
        let recorded = try #require(
            walk.recordedWalk(
                sessionID: UUID(),
                startedAt: recording.startedAt,
                endedAt: Fixture.tap.addingTimeInterval(780)
            )
        )
        #expect(recorded.fixes.first?.timestamp == granted)
        #expect(recorded.endedAt.timeIntervalSince(recorded.startedAt) == 600)
        #expect(recorded.activeSeconds == 600)
    }

    @Test("A refused prompt starts no clock")
    func aRefusalStartsNothing() async {
        let clock = Clock(at: Fixture.tap)
        let started = await WatchRecordingClock.starting(
            after: {
                clock.advance(by: 30)
                return false
            },
            now: clock.read
        )

        #expect(started == nil)
        #expect(clock.reads == 0)
    }

    @Test("Continuing an interrupted recording keeps the start it had")
    func continuingKeepsItsStart() {
        let header = WatchRecordingJournalHeader(sessionID: UUID(), startedAt: Fixture.tap)
        // An hour in, the battery went flat; the hiker continues an hour
        // after that, once the prompts asked again are answered.
        let breakEnded = Fixture.tap.addingTimeInterval(7200)
        let recording = WatchRecordingClock(continuing: header, at: breakEnded)

        #expect(recording.startedAt == Fixture.tap)
        #expect(recording.window.opensAt == breakEnded)
        #expect(!recording.window.admits(Fixture.tap.addingTimeInterval(3600)))
        #expect(recording.window.admits(breakEnded))
    }

    /// A clock that moves only when told to, and counts how often it is read.
    private final class Clock {
        private var now: Date
        private(set) var reads = 0

        init(at date: Date) { now = date }

        func advance(by seconds: TimeInterval) {
            now.addTimeInterval(seconds)
        }

        func read() -> Date {
            reads += 1
            return now
        }
    }

    private enum Fixture {
        /// When Start was pressed.
        static let tap = Date(timeIntervalSinceReferenceDate: 800_000_000)

        /// Offers a fix every thirty seconds from `start` to `end` seconds
        /// after the tap, walking north, the way the recorder does: each is
        /// asked of the window before the accumulator sees it.
        static func walk(
            from start: TimeInterval,
            to end: TimeInterval,
            into walk: inout WatchWalkAccumulator,
            through window: RecordingFixWindow
        ) {
            for seconds in stride(from: start, through: end, by: 30) {
                let timestamp = tap.addingTimeInterval(seconds)
                guard window.admits(timestamp) else { continue }
                walk.accept(
                    latitude: 47 + seconds * 0.00001,
                    longitude: 12,
                    timestamp: timestamp,
                    horizontalAccuracy: 5
                )
            }
        }
    }
}
