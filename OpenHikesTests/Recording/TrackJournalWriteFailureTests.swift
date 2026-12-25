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
        faults: JournalFaults,
        clock: TestClock? = nil
    ) -> TrackJournal {
        TrackJournal(directory: directory, clock: (clock ?? TestClock(start)).read, openHandle: faults.open)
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

    @Test("a journal that is not open says so, to a pause and to a write")
    func notOpen() async throws {
        let journal = journal(in: try Scratch.folder(), faults: JournalFaults())

        await #expect(throws: TrackJournalError.notOpen) { try await journal.pause(at: start) }
        await #expect(throws: TrackJournalError.notOpen) { try await journal.append(point(0)) }
    }

    /// Leaves `point` for the next write, which then has it and one more.
    private func appendRefused(
        _ point: RecordingPoint,
        to journal: TrackJournal,
        faults: JournalFaults
    ) async {
        faults.refuseWrites()
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.append(point) }
        faults.refuseWrites(nil)
    }

    @Test("a short write is cut back, so its retry and later fixes read back intact")
    func shortWriteRollsBack() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = journal(in: directory, faults: faults)
        try await journal.start(sessionID: UUID(), startedAt: start)
        await appendRefused(point(0), to: journal, faults: faults)

        // One whole record and 13 bytes of the next, then the disk refuses.
        faults.shortenNextWrite(keeping: TrackJournal.recordByteCount + 13)
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) {
            try await journal.append(point(1))
        }
        #expect(
            try fileSize(journal) == TrackJournal.headerByteCount,
            "the failed write leaves nothing behind, not even its whole first record"
        )

        try await journal.append(point(2))

        let expected = [point(0), point(1), point(2)]
        expectSameFixes(try #require(try await journal.loadSession()).points, expected)
        try await journal.close()
        expectSameFixes(try await recoveredPoints(in: directory), expected)
    }

    @Test("a failed synchronize is cut back, so its retry writes each fix once")
    func failedSynchronizeRollsBack() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = journal(in: directory, faults: faults)
        try await journal.start(sessionID: UUID(), startedAt: start)
        try await journal.append(point(0))
        await appendRefused(point(1), to: journal, faults: faults)

        faults.failNextSynchronize()
        await #expect(throws: CocoaError(.fileWriteUnknown)) {
            try await journal.append(point(2))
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
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = journal(in: directory, faults: faults)
        try await journal.start(sessionID: UUID(), startedAt: start)
        await appendRefused(point(0), to: journal, faults: faults)

        let tornSize = TrackJournal.headerByteCount + TrackJournal.recordByteCount + 13
        faults.shortenNextWrite(keeping: TrackJournal.recordByteCount + 13)
        faults.failTruncations(2)
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) {
            try await journal.append(point(1))
        }
        #expect(try fileSize(journal) == tornSize)

        await #expect(throws: CocoaError(.fileWriteUnknown)) {
            try await journal.append(point(2))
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
