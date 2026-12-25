//
//  TrackJournalWriteFailureTests+Owed.swift
//  OpenHikesTests
//
//  What a journal owes its files after a write that failed: everything it was
//  given, in the order it was given, once the disk takes writes again.
//

import Foundation
@testable import OpenHikes
import Testing

extension TrackJournalWriteFailureTests {
    private static let pointsOnDisk = 4

    private func time(_ index: Int) -> Date { point(index).timestamp }

    /// A journal whose files hold points 0 to 3, and nothing owed.
    private func journalOnDisk(
        in directory: URL,
        faults: JournalFaults,
        clock: TestClock? = nil
    ) async throws -> TrackJournal {
        let journal = journal(in: directory, faults: faults, clock: clock)
        try await journal.start(sessionID: UUID(), startedAt: start)
        for index in 0..<Self.pointsOnDisk {
            try await journal.append(point(index))
        }
        return journal
    }

    private func recoveredPauses(in directory: URL) async throws -> [RecordingPauseInterval] {
        try #require(try await TrackJournal(directory: directory).loadSession()).metadata.pausedIntervals
    }

    @Test("a pause and a resume whose writes fail are on disk with the next write that lands")
    func pauseAndResumeAreOwed() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = try await journalOnDisk(in: directory, faults: faults)
        faults.refuseWrites()

        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.append(point(4)) }
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.pause(at: time(5)) }
        #expect(try await recoveredPauses(in: directory).isEmpty, "no pause ahead of the point it follows")
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.resume(at: time(8)) }
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.append(point(9)) }
        #expect(await journal.writeFailure == .storageFull)

        let pauses = [RecordingPauseInterval(startedAt: time(5), endedAt: time(8))]
        let points = [0, 1, 2, 3, 4, 9].map(point)
        let open = try #require(try await journal.loadSession())
        expectSameFixes(open.points, points)
        #expect(open.metadata.pausedIntervals == pauses)

        faults.refuseWrites(nil)
        try await journal.flush()

        #expect(await journal.writeFailure == nil)
        expectSameFixes(try await recoveredPoints(in: directory), points)
        #expect(try await recoveredPauses(in: directory) == pauses)
    }

    @Test("a backdated pause whose cut fails takes the points back with the next write that lands")
    func backdatedPauseIsOwed() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = try await journalOnDisk(in: directory, faults: faults)
        try await journal.append(point(4))
        faults.failTruncations(1)

        await #expect(throws: CocoaError(.fileWriteUnknown)) { try await journal.pause(backdatedTo: time(1)) }
        let open = try #require(try await journal.loadSession())
        expectSameFixes(open.points, [point(0), point(1)])
        #expect(open.metadata.pausedIntervals == [RecordingPauseInterval(startedAt: time(1), endedAt: nil)])

        try await journal.resume(at: time(8))
        try await journal.append(point(9))
        try await journal.close()

        expectSameFixes(try await recoveredPoints(in: directory), [point(0), point(1), point(9)])
        #expect(
            try await recoveredPauses(in: directory) == [RecordingPauseInterval(startedAt: time(1), endedAt: time(8))]
        )
    }

    /// Only the metadata is left to write, and its file takes no write.
    @Test("a pause owed by itself is written with the next flush")
    func pauseAloneIsOwed() async throws {
        let directory = try Scratch.folder()
        let journal = try await journalOnDisk(in: directory, faults: JournalFaults())
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)

        await #expect(throws: CocoaError.self) { try await journal.pause(at: time(5)) }
        #expect(await journal.writeFailure == .other)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        #expect(try await recoveredPauses(in: directory).isEmpty)

        try await journal.flush()

        #expect(await journal.writeFailure == nil)
        #expect(try await recoveredPauses(in: directory) == [RecordingPauseInterval(startedAt: time(5), endedAt: nil)])
    }

    /// As on a full volume, which refuses a new file while the journal's last
    /// block still takes records.
    @Test("a fix on disk whose metadata could not be written is a write that failed")
    func metadataOfAFixIsOwed() async throws {
        let directory = try Scratch.folder()
        let clock = TestClock(start)
        let journal = try await journalOnDisk(in: directory, faults: JournalFaults(), clock: clock)
        clock.advance(by: 60)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)

        await #expect(throws: CocoaError.self) { try await journal.append(point(4)) }
        #expect(await journal.writeFailure == .other)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let refused = try #require(try await TrackJournal(directory: directory).loadSession())
        expectSameFixes(refused.points, (0...4).map(point))
        #expect(refused.metadata.lastUpdatedAt == start)

        try await journal.flush()

        #expect(await journal.writeFailure == nil)
        let written = try #require(try await TrackJournal(directory: directory).loadSession())
        expectSameFixes(written.points, (0...4).map(point))
        #expect(written.metadata.lastUpdatedAt == clock.now)
    }

    @Test("the widget's fixes are merged once, however often the merge is made again")
    func widgetFixesAreOwedOnce() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = try await journalOnDisk(in: directory, faults: faults)
        faults.refuseWrites()
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.append(point(4)) }
        let widgetFixes = [point(30), point(60)]

        #expect(try await journal.mergeWidgetFixes(widgetFixes) == 2)
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.flush() }
        #expect(try await journal.mergeWidgetFixes(widgetFixes) == 0)
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.append(point(70)) }
        faults.refuseWrites(nil)
        try await journal.flush()
        #expect(try await journal.mergeWidgetFixes(widgetFixes) == 0)
        try await journal.close()

        expectSameFixes(try await recoveredPoints(in: directory), [0, 1, 2, 3, 4, 30, 60, 70].map(point))
    }

    @Test("a disk that stays full is asked for no more at each fix as the walk grows")
    func retriesStaySmall() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = try await journalOnDisk(in: directory, faults: faults)
        faults.refuseWrites()

        for index in Self.pointsOnDisk..<1000 {
            try? await journal.append(point(index))
        }

        #expect(faults.refusedByteCounts.count > 900, "a fix tries again, so one is enough once there is room")
        #expect(try #require(faults.refusedByteCounts.max()) <= 256 * TrackJournal.recordByteCount)

        faults.refuseWrites(nil)
        try await journal.append(point(1000))
        try await journal.close()
        expectSameFixes(try await recoveredPoints(in: directory), (0...1000).map(point))
    }

    @Test("a torn record an earlier launch left is cut by a later write, if not by the first")
    func tornTailIsOwed() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let earlier = try await journalOnDisk(in: directory, faults: faults)
        try await earlier.close()
        let handle = try FileHandle(forWritingTo: earlier.journalURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 7, count: TrackJournal.recordByteCount / 2))
        try handle.close()
        faults.failTruncations(1)
        let journal = journal(in: directory, faults: faults)

        try await journal.reopenForAppending()
        await #expect(throws: CocoaError(.fileWriteUnknown)) { try await journal.append(point(4)) }
        expectSameFixes(try #require(try await journal.loadSession()).points, (0...4).map(point))
        try await journal.close()

        expectSameFixes(try await recoveredPoints(in: directory), (0...4).map(point))
    }

    @Test("a finish that fails loses nothing, and can be made again")
    func finishCanBeMadeAgain() async throws {
        let directory = try Scratch.folder()
        let faults = JournalFaults()
        let journal = try await journalOnDisk(in: directory, faults: faults)
        faults.refuseWrites()
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await journal.append(point(4)) }

        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) {
            try await journal.finish(at: time(5), customName: "Ridge")
        }
        faults.refuseWrites(nil)
        try await journal.finish(at: time(6), customName: "Summit")

        let session = try #require(try await TrackJournal(directory: directory).loadSession())
        expectSameFixes(session.points, (0...4).map(point))
        #expect(session.metadata.endedAt == time(6))
        #expect(session.metadata.customName == "Summit")
    }
}
