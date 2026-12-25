//
//  WatchRecordingRecoveryTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Watch recording recovery at launch")
struct WatchRecordingRecoveryTests {
    @Test("No journal is nothing to recover")
    func missingJournalIsNothing() async throws {
        try await withStore { journal, queue in
            #expect(await WatchRecordingRecovery.checking(journal, against: queue) == .nothing)

            try FileManager.default.createDirectory(
                at: journal.url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try WatchRecordingJournalEntry.fix(Fixture.fix(step: 0)).line().write(to: journal.url)
            #expect(await WatchRecordingRecovery.checking(journal, against: queue) == .nothing)
        }
    }

    /// Taken for none, a journal that would not read let Start through, and
    /// Start's header replaced what may have been the only copy of a walk
    /// (#1573). Asked again once whatever kept it from reading has passed,
    /// it is offered as any other.
    @Test("A journal that cannot be read is not taken for none, and is offered once it reads")
    func unreadableJournalIsNotNothing() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let manager = FileManager.default
            try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: journal.url.path)

            #expect(await WatchRecordingRecovery.checking(journal, against: queue) == .unreadable)

            try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.url.path)
            let recovery = await WatchRecordingRecovery.checking(journal, against: queue)
            guard case .offer(let recovered) = recovery else {
                Issue.record("Expected an offer, got \(recovery)")
                return
            }
            #expect(recovered.header == Fixture.header)
            #expect(recovered.accumulator.fixes.count == 4)
        }
    }

    /// What a Discard met when the journal's directory would not open: the
    /// read and the removal both refused. Had the refused removal read as
    /// done, Start would have come back with the walk still on disk, and the
    /// next launch that could read it would offer the discarded walk again.
    @Test("A journal that can be neither read nor removed is still there, and offered once it reads")
    func journalNeitherReadNorRemovedIsOfferedLater() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let manager = FileManager.default
            let directory = journal.url.deletingLastPathComponent().path
            try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: directory)
            defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory) }

            #expect(await WatchRecordingRecovery.checking(journal, against: queue) == .unreadable)
            #expect(throws: CocoaError.self) { try journal.remove() }

            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory)
            let recovery = await WatchRecordingRecovery.checking(journal, against: queue)
            guard case .offer(let recovered) = recovery else {
                Issue.record("Expected an offer, got \(recovery)")
                return
            }
            #expect(recovered.header == Fixture.header)
        }
    }

    @Test("A journal whose walk is not on the queue is offered")
    func unqueuedJournalIsOffered() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            #expect(await queue.enqueue(Fixture.otherWalk) != nil)

            let recovery = await WatchRecordingRecovery.checking(journal, against: queue)
            guard case .offer(let recovered) = recovery else {
                Issue.record("Expected an offer, got \(recovery)")
                return
            }
            #expect(recovered.header == Fixture.header)
            #expect(recovered.accumulator.fixes.count == 4)
        }
    }

    @Test("A walk refused twice stays recoverable until a retry queues the same session")
    func refusedWriteCanBeRetried() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let recovered = try #require(try journal.recover())
            let walk = try #require(recovered.finishedWalk())
            // A file in the queue directory's place prevents the write.
            try Data().write(to: queue.directory)
            for _ in 0..<2 {
                #expect(await queue.enqueue(walk) == nil)
                #expect(await WatchRecordingRecovery.checking(journal, against: queue) == .offer(recovered))
            }

            try FileManager.default.removeItem(at: queue.directory)
            #expect(await queue.enqueue(walk)?.sessionIDs == [walk.sessionID])
            let relaunched = WatchWalkQueue(directory: queue.directory)
            #expect(await relaunched.walk(walk.sessionID) == walk)
            #expect(await WatchRecordingRecovery.checking(journal, against: relaunched) == .alreadyQueued)
        }
    }

    @Test("A walk already on the queue is not offered a second time")
    func queuedWalkIsNotOfferedAgain() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let recovered = try #require(try journal.recover())
            #expect(await queue.enqueue(try #require(recovered.finishedWalk())) != nil)

            let relaunched = WatchWalkQueue(directory: queue.directory)
            #expect(await WatchRecordingRecovery.checking(journal, against: relaunched) == .alreadyQueued)
        }
    }

    /// A disk that refused to delete the journal leaves it behind a walk the
    /// phone already has, and so does a receipt that lands before the check
    /// asks. The phone keeps a session's first arrival, so Save Hike has to
    /// send the session it knows, and Continue one it does not.
    @Test("A walk the phone has confirmed is offered: saved it is a repeat, and carried on it is not")
    func confirmedWalkIsSavedAsARepeatAndCarriedOnAsAnother() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let confirmed = try #require(Fixture.walk(steps: 3))
            #expect(await queue.enqueue(confirmed) != nil)
            #expect(await queue.remove(confirmed.sessionID).isEmpty)

            let recovered = try #require(offered(await WatchRecordingRecovery.checking(journal, against: queue)))
            #expect(recovered.finishedWalk()?.sessionID == confirmed.sessionID)

            let sessionID = try Fixture.carryOn(recovered, through: 9...12, in: journal)
            let carriedOn = try #require(try journal.recover()?.finishedWalk())
            #expect(carriedOn.sessionID == sessionID && sessionID != confirmed.sessionID)
            #expect(carriedOn.startedAt == confirmed.startedAt)
            #expect(carriedOn.fixes.count == 8)
        }
    }

    /// The copy could not be read at launch, and can be once the hiker has
    /// answered. It goes across when it likes, before Stop or after.
    @Test("A walk carried on goes on the queue beside the copy the last Stop queued, and both are whole")
    func continuedWalkGoesBesideTheCopy() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let copy = try #require(Fixture.walk(steps: 4))
            let file = try #require(await queue.enqueue(copy)?.written)
            let manager = FileManager.default
            try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
            let recovered = try #require(offered(await WatchRecordingRecovery.checking(journal, against: queue)))
            try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)

            _ = try Fixture.carryOn(recovered, through: 9...12, in: journal)
            let stopped = try #require(try journal.recover()?.finishedWalk())
            #expect(await queue.enqueue(stopped)?.sessionIDs == [copy.sessionID, stopped.sessionID])
            #expect(await queue.walk(copy.sessionID) == copy)
            #expect(await queue.walk(stopped.sessionID)?.fixes.count == 8)
        }
    }

    /// 1.8.1 and earlier carried a recording on under the same session. The
    /// queue sends the shorter copy whatever the hiker is being asked, and
    /// saved under its session the whole walk would be dropped as a repeat, at
    /// this launch or, with the copy confirmed and gone, at the next.
    @Test("A journal ahead of its queued walk is offered whole, as a session the phone cannot have")
    func journalAheadOfItsQueuedWalkIsOfferedAsAnother() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 6, to: journal)
            let copy = try #require(Fixture.walk(steps: 3))
            #expect(await queue.enqueue(copy) != nil)

            let relaunched = WatchWalkQueue(directory: queue.directory)
            let recovered = try #require(offered(await WatchRecordingRecovery.checking(journal, against: relaunched)))
            let saved = try #require(recovered.finishedWalk())
            #expect(saved.fixes.count == 7)
            #expect(saved.sessionID != copy.sessionID)

            #expect(await relaunched.remove(copy.sessionID).isEmpty)
            #expect(await WatchRecordingRecovery.checking(journal, against: relaunched) == .offer(recovered))
        }
    }

    /// Stop writes the walk from the accumulator and lets the journal go
    /// without writing what it still held, so a queued walk can be a batch
    /// of fixes ahead of the journal beside it.
    @Test("A queued walk ahead of its journal is the walk, not a second offer")
    func queuedWalkAheadOfItsJournalIsTaken() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            #expect(await queue.enqueue(try #require(Fixture.walk(steps: 6))) != nil)

            let relaunched = WatchWalkQueue(directory: queue.directory)
            #expect(await WatchRecordingRecovery.checking(journal, against: relaunched) == .alreadyQueued)
        }
    }

    /// What Save Hike asks before it keeps the queue's copy in place of the
    /// journal's walk.
    @Test("A queued walk holds its journal only when it is the same recording, carried at least as far")
    func walkHoldsItsJournal() async throws {
        try await withStore { journal, _ in
            try Fixture.write(steps: 6, to: journal)
            let recovered = try #require(try journal.recover())
            let same = try #require(Fixture.walk(steps: 6))
            #expect(recovered.isHeld(by: same))
            #expect(recovered.isHeld(by: try #require(Fixture.walk(steps: 9))))

            #expect(!recovered.isHeld(by: try #require(Fixture.walk(steps: 3))))
            var other = same
            other.sessionID = UUID()
            #expect(!recovered.isHeld(by: other))
            // As many fixes, and the last not the journal's.
            other = same
            other.fixes[6].timestamp.addTimeInterval(1)
            #expect(!recovered.isHeld(by: other))
        }
    }

    @Test("A queued walk that does not decode leaves the journal offered")
    func undecodableQueuedWalkIsOffered() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let recovered = try #require(try journal.recover())
            let walk = try #require(recovered.finishedWalk())
            let file = try #require(await queue.enqueue(walk)?.written)
            try Data("{".utf8).write(to: file)

            let relaunched = WatchWalkQueue(directory: queue.directory)
            let recovery = await WatchRecordingRecovery.checking(journal, against: relaunched)
            guard case .offer(let recovered) = recovery else {
                Issue.record("Expected an offer, got \(recovery)")
                return
            }
            #expect(recovered.sessionID == walk.sessionID)
        }
    }

    @Test("A torn tail is cut off at launch, so the walk carries on after a whole line")
    func tornTailIsCutAtLaunch() async throws {
        try await withStore { journal, queue in
            try Fixture.write(steps: 3, to: journal)
            let whole = try Data(contentsOf: journal.url)
            let torn = try WatchRecordingJournalEntry.fix(Fixture.fix(step: 4)).line()
            let handle = try FileHandle(forWritingTo: journal.url)
            try handle.seekToEnd()
            try handle.write(contentsOf: torn.prefix(torn.count / 2))
            try handle.close()

            let recovery = await WatchRecordingRecovery.checking(journal, against: queue)
            guard case .offer(let recovered) = recovery else {
                Issue.record("Expected an offer, got \(recovery)")
                return
            }
            #expect(recovered.accumulator.fixes.count == 4)
            #expect(try Data(contentsOf: journal.url) == whole)
        }
    }

    private func offered(
        _ recovery: WatchRecordingRecovery,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> WatchRecoveredRecording? {
        if case .offer(let recovered) = recovery { return recovered }
        Issue.record("Expected an offer, got \(recovery)", sourceLocation: sourceLocation)
        return nil
    }

    private func withStore(
        _ body: (WatchRecordingJournalFile, WatchWalkQueue) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "watch-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(
            WatchRecordingJournalFile(url: directory.appending(path: "recording.jsonl")),
            WatchWalkQueue(directory: directory.appending(path: "walks"))
        )
    }

    private enum Fixture {
        static let start = Date(timeIntervalSince1970: 1_700_000_000)
        static let header = WatchRecordingJournalHeader(
            sessionID: UUID(uuidString: "77777777-7777-7777-7777-777777777777") ?? UUID(),
            startedAt: start.addingTimeInterval(-5),
            title: "Thumsee Loop"
        )

        /// About 11 m due north a step, which every gate keeps.
        static func fix(step: Int) -> WatchRecordedFix {
            WatchFixFixture.walkingNorth(step: step, at: start.addingTimeInterval(Double(step) * 8))
        }

        /// A walk of another session, already waiting for the phone.
        static let otherWalk = WatchRecordedWalk(
            sessionID: UUID(),
            startedAt: start,
            endedAt: start.addingTimeInterval(8),
            distanceMeters: 11,
            activeSeconds: 8,
            fixes: [fix(step: 0), fix(step: 1)]
        )

        /// A journal as a recording of `0...steps` would have left it.
        static func write(steps: Int, to journal: WatchRecordingJournalFile) throws {
            try journal.begin(header)
            try journal.append((0...steps).map { .fix(fix(step: $0)) })
        }

        /// What Continue and the fixes after it write, by a relaunch. Answers
        /// the session they are under.
        static func carryOn(
            _ recovered: WatchRecoveredRecording,
            through steps: ClosedRange<Int>,
            in journal: WatchRecordingJournalFile
        ) throws -> UUID {
            var writer = WatchRecordingJournalWriter(file: journal)
            let now = fix(step: steps.lowerBound).timestamp.addingTimeInterval(-1)
            let sessionID = writer.carryOn(recovered, paused: false, autoPaused: false, at: now)
            for step in steps { try writer.record(.fix(fix(step: step)), at: fix(step: step).timestamp) }
            try writer.flush()
            return sessionID
        }

        /// The walk Stop would have queued for a recording of `0...steps`.
        static func walk(steps: Int) -> WatchRecordedWalk? {
            var accumulator = WatchWalkAccumulator()
            for fix in (0...steps).map(fix(step:)) {
                accumulator.accept(
                    latitude: fix.latitude,
                    longitude: fix.longitude,
                    timestamp: fix.timestamp,
                    horizontalAccuracy: fix.horizontalAccuracy
                )
            }
            return accumulator.recordedWalk(
                sessionID: header.sessionID,
                startedAt: header.startedAt,
                endedAt: fix(step: steps).timestamp.addingTimeInterval(2),
                title: header.title
            )
        }
    }
}
