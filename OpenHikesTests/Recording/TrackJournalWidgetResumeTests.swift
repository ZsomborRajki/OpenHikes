//
//  TrackJournalWidgetResumeTests.swift
//  OpenHikesTests
//
//  A widget fix merged after a pause: the first point after it opens the
//  walk's next run, whichever device took it (#1973). See
//  ``TrackJournal/opensRunAfterPause(at:pauses:recorded:lastAccepted:)``.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Track journal: a widget fix after a pause")
struct TrackJournalWidgetResumeTests {
    private static let secondsPerPoint: TimeInterval = 10
    private static let widgetFlags: RecordingPointFlags = .widgetSourced
    private static let resumedWidgetFlags: RecordingPointFlags = [.widgetSourced, .resumed]

    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    private func time(_ index: Int) -> Date {
        start.addingTimeInterval(Double(index) * Self.secondsPerPoint)
    }

    /// The phone's point taken `index` tens of seconds into the walk.
    private func point(_ index: Int, flags: RecordingPointFlags = []) -> RecordingPoint {
        RecordingPoint(
            latitude: 47.63 + Double(index) * 0.0001,
            longitude: 12.86,
            timestamp: time(index),
            horizontalAccuracy: 8,
            flags: flags
        )
    }

    private func widgetFix(_ index: Int) -> RecordingPoint {
        RecordingPoint(
            latitude: 47.63 + Double(index) * 0.0001,
            longitude: 12.861,
            timestamp: time(index),
            horizontalAccuracy: 20,
            flags: .widgetSourced
        )
    }

    /// Points 0, 1 and 3 of the phone's, resumed at 20 after a pause at 3, or
    /// after a gap nothing paused.
    private func resumedJournal(in directory: URL, wasPaused: Bool = true) async throws -> TrackJournal {
        let journal = TrackJournal(directory: directory, clock: TestClock(start).read)
        try await journal.start(sessionID: UUID(), startedAt: start)
        for index in [0, 1, 3] {
            try await journal.append(point(index))
        }
        if wasPaused { try await journal.pause(at: time(3)) }
        try await journal.resume(at: time(20))
        return journal
    }

    private func flags(at date: Date, in journal: TrackJournal) async throws -> RecordingPointFlags? {
        try await journal.loadSession()?.points.first { $0.timestamp == date }?.flags
    }

    @Test("the widget's fix that is the first point after a pause is marked as the resume")
    func firstFixAfterAPauseOpensARun() async throws {
        let directory = try Scratch.folder()
        let journal = try await resumedJournal(in: directory)

        // One before the pause, the first after it and one after that, in
        // one merge and out of order.
        let merged = try await journal.mergeWidgetFixes([widgetFix(25), widgetFix(2), widgetFix(22)])

        #expect(merged == 3)
        #expect(try await flags(at: time(22), in: journal) == Self.resumedWidgetFlags)
        #expect(try await flags(at: time(25), in: journal) == Self.widgetFlags)
        #expect(try await flags(at: time(2), in: journal) == Self.widgetFlags)
        // So the leg across the pause is no leg walked, and the one after it is.
        let session = try #require(try await journal.loadSession())
        let normalized = RecordingPreparation.normalizedPoints(session.points)
        #expect(normalized.map { $0.flags.contains(.resumed) } == [false, false, false, false, true, false])
    }

    /// The phone's own first fix after the resume already opens the run.
    @Test("a widget fix after the phone's first fix after a pause is not marked")
    func fixAfterThePhonesResumeIsWalked() async throws {
        let directory = try Scratch.folder()
        let journal = try await resumedJournal(in: directory)
        try await journal.append(point(21, flags: .resumed))

        #expect(try await journal.mergeWidgetFixes([widgetFix(24)]) == 1)

        #expect(try await flags(at: time(24), in: journal) == Self.widgetFlags)
    }

    /// Merged one at a time, as the widget's anchors usually are.
    @Test("a second widget fix after a pause, merged later, is not marked")
    func laterMergeAfterTheFirstIsWalked() async throws {
        let directory = try Scratch.folder()
        let journal = try await resumedJournal(in: directory)

        #expect(try await journal.mergeWidgetFixes([widgetFix(22)]) == 1)
        #expect(try await journal.mergeWidgetFixes([widgetFix(40)]) == 1)

        #expect(try await flags(at: time(22), in: journal) == Self.resumedWidgetFlags)
        #expect(try await flags(at: time(40), in: journal) == Self.widgetFlags)
    }

    /// A walk the app lost, or one a failure ended, is resumed with no pause
    /// open. What the widget took in the gap before is still walked.
    @Test("the widget's first fix after a Resume with no pause open is marked, and none before it")
    func resumeWithoutAPauseOpensARun() async throws {
        let directory = try Scratch.folder()
        let journal = try await resumedJournal(in: directory, wasPaused: false)

        #expect(try await journal.mergeWidgetFixes([widgetFix(12), widgetFix(22), widgetFix(25)]) == 3)

        #expect(try await flags(at: time(12), in: journal) == Self.widgetFlags)
        #expect(try await flags(at: time(22), in: journal) == Self.resumedWidgetFlags)
        #expect(try await flags(at: time(25), in: journal) == Self.widgetFlags)
    }

    @Test("a Resume with no pause open is kept as a pause of no length, and the next pause is its own")
    func resumeWithoutAPauseIsKept() async throws {
        let directory = try Scratch.folder()
        let journal = try await resumedJournal(in: directory, wasPaused: false)
        try await journal.pause(at: time(30))
        try await journal.close()

        let session = try #require(try await TrackJournal(directory: directory).loadSession())
        #expect(session.metadata.pausedIntervals == [
            RecordingPauseInterval(startedAt: time(20), endedAt: time(20)),
            RecordingPauseInterval(startedAt: time(30), endedAt: nil),
        ])
    }

    @Test("a widget fix in a journal never paused is not marked")
    func noPauseNoMark() async throws {
        let directory = try Scratch.folder()
        let journal = TrackJournal(directory: directory, clock: TestClock(start).read)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(point(0))

        #expect(try await journal.mergeWidgetFixes([widgetFix(5)]) == 1)

        #expect(try await flags(at: time(5), in: journal) == Self.widgetFlags)
    }
}
