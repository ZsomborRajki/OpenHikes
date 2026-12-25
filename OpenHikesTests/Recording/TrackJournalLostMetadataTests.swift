//
//  TrackJournalLostMetadataTests.swift
//  OpenHikesTests
//
//  A journal whose `recording.json` is gone or does not decode, read back from
//  its own records. What the recorder does with it is in
//  `HikeRecorderTests+LostMetadata.swift`.
//

import Foundation
@testable import OpenHikes
import Testing

/// How a recording loses its metadata.
enum MetadataLoss: CaseIterable {
    case damaged, empty, missing

    func befall(_ journal: TrackJournal) throws {
        switch self {
        case .damaged: try Data("not a recording".utf8).write(to: journal.metadataURL)
        case .empty: try Data().write(to: journal.metadataURL)
        case .missing: try FileManager.default.removeItem(at: journal.metadataURL)
        }
    }
}

@Suite("Track journal: lost metadata")
struct TrackJournalLostMetadataTests {
    private static let secondsPerPoint: TimeInterval = 10
    private static let sessionID = UUID()
    /// When the journal is read back, long after its last fix.
    private static let readAt = 1000

    private let start = Date(timeIntervalSince1970: 1_750_000_000)
    private let directory: URL

    init() throws {
        directory = try Scratch.folder()
    }

    private func time(_ index: Int) -> Date {
        start.addingTimeInterval(Double(index) * Self.secondsPerPoint)
    }

    private func point(_ index: Int, _ flags: RecordingPointFlags = []) -> RecordingPoint {
        RecordingPoint(
            latitude: 47.63 + Double(index) * 0.0001,
            longitude: 12.86,
            timestamp: time(index),
            horizontalAccuracy: 8,
            flags: flags
        )
    }

    /// Fixes 0 to 2, a pause from 3 to 5, fixes 6 and 7, and a Stop.
    private func stoppedJournal() async throws -> TrackJournal {
        let journal = TrackJournal(directory: directory, clock: TestClock(start).read)
        try await journal.start(sessionID: Self.sessionID, startedAt: start)
        for index in 0...2 { try await journal.append(point(index)) }
        try await journal.pause(at: time(3))
        try await journal.resume(at: time(5))
        try await journal.append(point(6, .resumed))
        try await journal.append(point(7))
        try await journal.finish(at: time(8), customName: "Ridge", offeredTitle: "Morning Hike")
        return journal
    }

    private func laterLaunch() -> TrackJournal {
        TrackJournal(directory: directory, clock: TestClock(time(Self.readAt)).read)
    }

    private func metadata(pauses: [RecordingPauseInterval], lastFix: Int) -> TrackJournalMetadata {
        TrackJournalMetadata(
            sessionID: Self.sessionID,
            startedAt: start,
            lastUpdatedAt: time(lastFix),
            pausedIntervals: pauses + [RecordingPauseInterval(startedAt: time(Self.readAt), endedAt: nil)]
        )
    }

    private func recovered(from records: [RecordingPoint]) -> TrackJournalMetadata {
        TrackJournalMetadata(
            recovering: Self.sessionID,
            startedAt: start,
            from: records,
            pausedAt: time(Self.readAt)
        )
    }

    // MARK: - Read

    @Test("a walk whose metadata is lost is read back whole, and paused from now", arguments: MetadataLoss.allCases)
    func readBackPaused(_ loss: MetadataLoss) async throws {
        let written = try await stoppedJournal()
        let points = try #require(try await written.loadSession()).points
        try loss.befall(written)
        let journal = laterLaunch()
        let expected = metadata(
            pauses: [RecordingPauseInterval(startedAt: time(2), endedAt: time(6))],
            lastFix: 7
        )

        let closed = try #require(try await journal.loadSession())
        #expect(closed.metadata == expected, "not stopped any more, nor named")
        #expect(closed.points == points)

        try await journal.reopenForAppending()
        let open = try #require(try await journal.loadSession())
        #expect(open.metadata == expected)
        #expect(open.points == points)
    }

    @Test("a widget fix merged late, behind newer records, is where it was taken")
    func lateRecordIsInItsPlace() {
        let records = [point(0), point(1), point(8, .resumed), point(9), point(4, .widgetSourced)]

        #expect(recovered(from: records) == metadata(
            pauses: [RecordingPauseInterval(startedAt: time(4), endedAt: time(8))],
            lastFix: 9
        ))
    }

    @Test("a pause ahead of the first fix began with the recording")
    func pauseAheadOfTheFirstFix() {
        #expect(recovered(from: [point(4, .resumed), point(5)]) == metadata(
            pauses: [RecordingPauseInterval(startedAt: start, endedAt: time(4))],
            lastFix: 5
        ))
    }

    @Test("a recording with no fix was last heard of when it began")
    func noRecords() {
        #expect(recovered(from: []) == metadata(pauses: [], lastFix: 0))
    }

    // MARK: - Left alone

    @Test("metadata that cannot be read right now is not lost, and reads as it was later")
    func unreadableIsNotLost() async throws {
        let written = try await stoppedJournal()
        let saved = try await written.loadSession()
        let journal = laterLaunch()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: journal.metadataURL.path)

        await #expect(throws: TrackJournalError.self) { _ = try await journal.loadSession() }
        await #expect(throws: TrackJournalError.self) { try await journal.reopenForAppending() }

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journal.metadataURL.path)
        #expect(try await journal.loadSession() == saved)
    }

    @Test("a journal of another version is refused with its metadata lost too")
    func anotherVersionIsRefused() async throws {
        let written = try await stoppedJournal()
        try MetadataLoss.missing.befall(written)
        var bytes = try Data(contentsOf: written.journalURL)
        bytes[4] = 2
        try bytes.write(to: written.journalURL)

        await #expect(throws: TrackJournalError.unsupportedVersion(2)) {
            _ = try await laterLaunch().loadSession()
        }
    }

    // MARK: - Merged and written

    @Test("the widget's fixes join the walk after its last fix, and none joins a pause")
    func widgetFixesAreMerged() async throws {
        try MetadataLoss.missing.befall(try await stoppedJournal())
        let journal = laterLaunch()

        let merged = try await journal.mergeWidgetFixes([4, 100].map { point($0, .widgetSourced) })
        try await journal.close()

        #expect(merged == 1)
        let onDisk = try #require(try await TrackJournal(directory: directory).loadSession())
        #expect(onDisk.points.map(\.timestamp) == [0, 1, 2, 6, 7, 100].map(time))
        #expect(onDisk.points.last?.flags == .widgetSourced, "walked on to, from the last fix")
        #expect(onDisk.metadata.pausedIntervals == metadata(
            pauses: [RecordingPauseInterval(startedAt: time(2), endedAt: time(6))],
            lastFix: 7
        ).pausedIntervals)
    }

    @Test("the metadata is on disk again with the first change after it, and owed while that cannot be written")
    func writtenWithTheNextChange() async throws {
        try MetadataLoss.missing.befall(try await stoppedJournal())
        let journal = laterLaunch()
        try await journal.reopenForAppending()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)

        await #expect(throws: TrackJournalError.self) { try await journal.resume(at: time(1001)) }
        #expect(await journal.writeFailure == .other)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        #expect(!FileManager.default.fileExists(atPath: journal.metadataURL.path))

        try await journal.close()

        #expect(await journal.writeFailure == nil)
        let onDisk = try #require(try await TrackJournal(directory: directory).loadSession())
        #expect(onDisk.metadata.pausedIntervals == [
            RecordingPauseInterval(startedAt: time(2), endedAt: time(6)),
            RecordingPauseInterval(startedAt: time(Self.readAt), endedAt: time(1001)),
        ])
    }

    // MARK: - Start

    /// The metadata is written last, so an app that ends first leaves a journal
    /// without any.
    @Test("a journal started with carried points is never on disk without them")
    func carriedPointsComeWithTheHeader() async throws {
        let carried = (0..<300).map { point($0) }
        let journalURL = directory.appendingPathComponent("recording.otrk")
        let copy = directory.appendingPathComponent("first.otrk")
        let journal = TrackJournal(directory: directory, clock: TestClock(start).read) { url in
            try FileManager.default.copyItem(at: url, to: copy)
            return try FileHandle(forWritingTo: url)
        }
        try await journal.start(sessionID: Self.sessionID, startedAt: start, carrying: carried)
        try await journal.discard()
        try FileManager.default.moveItem(at: copy, to: journalURL)

        let session = try #require(try await laterLaunch().loadSession())

        #expect(session.points == carried)
        #expect(session.metadata == metadata(pauses: [], lastFix: 299))
    }

    @Test("a Start that fails leaves no journal to come back as a recording")
    func failedStartLeavesNothing() async throws {
        let faults = JournalFaults()
        faults.failOpens(1)
        let journal = TrackJournal(directory: directory, openHandle: faults.open)

        await #expect(throws: TrackJournalError.self) {
            try await journal.start(sessionID: Self.sessionID, startedAt: start, carrying: [point(0)])
        }

        #expect(try await laterLaunch().loadSession() == nil)
        #expect(!FileManager.default.fileExists(atPath: journal.journalURL.path))
    }
}
