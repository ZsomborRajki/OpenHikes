//
//  TrackJournalWriteFailureTests.swift
//  OpenHikesTests
//
//  A flush that fails keeps its points and retries them. This suite makes
//  sure the retry lands where the failed write started, not after whatever
//  part of it reached the disk: the file is fixed-width, so one torn record
//  ahead of a retried batch moves every record behind it to the wrong offset
//  and recovery reads back garbage fixes.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Track journal write failures")
struct TrackJournalWriteFailureTests {
    let start = Date(timeIntervalSince1970: 1_750_000_000)

    func sandbox() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "recording-journal-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    func point(_ index: Int) -> RecordingPoint {
        RecordingPoint(
            latitude: 47.63 + Double(index) * 0.0001,
            longitude: 12.86,
            timestamp: start.addingTimeInterval(Double(index) * 10),
            horizontalAccuracy: 8,
            elevation: 600 + Double(index),
            flags: index == 1 ? .resumed : []
        )
    }

    func journal(
        in directory: URL,
        faults: JournalFaults
    ) -> TrackJournal {
        TrackJournal(directory: directory, clock: TestClock(start).read, openHandle: faults.open)
    }

    func fileSize(_ journal: TrackJournal) throws -> Int? {
        try FileManager.default.attributesOfItem(
            atPath: journal.journalURL.path
        )[.size] as? Int
    }

    /// What a fresh launch reads back, rather than what the open journal
    /// says about itself.
    func recoveredPoints(in directory: URL) async throws -> [RecordingPoint] {
        try #require(
            try await TrackJournal(directory: directory).loadSession()
        ).points
    }

    func expectSameFixes(
        _ actual: [RecordingPoint],
        _ expected: [RecordingPoint],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(
            actual.map(\.timestamp) == expected.map(\.timestamp),
            "every fix once, in order",
            sourceLocation: sourceLocation
        )
        #expect(actual.map(\.latitude) == expected.map(\.latitude), sourceLocation: sourceLocation)
        #expect(actual.map(\.flags) == expected.map(\.flags), sourceLocation: sourceLocation)
    }

    @Test("a short write is cut back, so its retry and later fixes read back intact")
    func shortWriteRollsBack() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let faults = JournalFaults()
        let journal = journal(in: directory, faults: faults)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(point(0))
        try await journal.append(point(1))

        // One whole record and 13 bytes of the next, then the disk refuses.
        faults.shortenNextWrite(keeping: TrackJournal.recordByteCount + 13)
        await #expect(throws: TrackJournalError.self) {
            try await journal.flush()
        }
        #expect(
            try fileSize(journal) == TrackJournal.headerByteCount,
            "the failed batch leaves nothing behind, not even its whole first record"
        )

        try await journal.flush()
        try await journal.append(point(2))
        try await journal.flush()

        let expected = [point(0), point(1), point(2)]
        expectSameFixes(try #require(try await journal.loadSession()).points, expected)
        try await journal.close()
        expectSameFixes(try await recoveredPoints(in: directory), expected)
    }

    @Test("a failed synchronize is cut back, so its retry writes each fix once")
    func failedSynchronizeRollsBack() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let faults = JournalFaults()
        let journal = journal(in: directory, faults: faults)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(point(0))
        try await journal.flush()
        try await journal.append(point(1))
        try await journal.append(point(2))

        faults.failNextSynchronize()
        await #expect(throws: TrackJournalError.self) {
            try await journal.flush()
        }
        #expect(
            try fileSize(journal)
                == TrackJournal.headerByteCount + TrackJournal.recordByteCount
        )

        try await journal.flush()
        try await journal.close()
        expectSameFixes(
            try await recoveredPoints(in: directory),
            [point(0), point(1), point(2)]
        )
    }

    @Test("a torn tail that cannot be cut back refuses every write until it can")
    func failedRollbackRefusesWrites() async throws {
        let directory = try sandbox()
        defer { try? FileManager.default.removeItem(at: directory) }
        let faults = JournalFaults()
        let journal = journal(in: directory, faults: faults)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(point(0))
        try await journal.append(point(1))

        let tornSize = TrackJournal.headerByteCount + TrackJournal.recordByteCount + 13
        faults.shortenNextWrite(keeping: TrackJournal.recordByteCount + 13)
        faults.failTruncations(2)
        await #expect(throws: TrackJournalError.self) {
            try await journal.flush()
        }
        #expect(try fileSize(journal) == tornSize)

        try await journal.append(point(2))
        await #expect(throws: TrackJournalError.self) {
            try await journal.flush()
        }
        #expect(
            try fileSize(journal) == tornSize,
            "nothing is written after a torn record"
        )

        try await journal.flush()
        try await journal.close()
        expectSameFixes(
            try await recoveredPoints(in: directory),
            [point(0), point(1), point(2)]
        )
    }
}
