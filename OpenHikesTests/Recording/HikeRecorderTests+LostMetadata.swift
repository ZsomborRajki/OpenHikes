//
//  HikeRecorderTests+LostMetadata.swift
//  OpenHikesTests
//
//  An interrupted recording whose `recording.json` is gone or does not decode.
//  What its journal says without it is in `TrackJournalLostMetadataTests.swift`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension HikeRecorderTests {
    /// Recent enough that the launch would have resumed it by itself.
    @Test("a recording that lost its metadata comes back paused, photographs and all", arguments: MetadataLoss.allCases)
    func lostMetadataComesBackPaused(_ loss: MetadataLoss) async throws {
        let walk = try await interruptedWalk()
        try loss.befall(walk.journal)
        let sharedStore = StubRecordingSharedStateStore()
        await sharedStore.setPendingFixes([widgetFix(for: walk)])
        let recorder = makeRecorder(sharedStateStore: sharedStore, photoStore: walk.photos.store)

        await recorder.recoverOpenSession()

        #expect(recorder.phase == .paused)
        #expect(source.startCount == 0)
        #expect(recorder.sessionID == walk.sessionID)
        #expect(recorder.currentHike?.id == walk.sessionID)
        #expect(recorder.currentHike?.photos.count == 1)
        #expect(photoCount(walk) == 1)
        guard case .needsDecision(let summary) = recorder.recoveryState else {
            Issue.record("the hiker should be asked, not shown \(recorder.recoveryState)")
            return
        }
        #expect(summary.startedAt == walk.saved.metadata.startedAt)
        #expect(summary.lastUpdatedAt == walk.saved.points.last?.timestamp)
        #expect(summary.pointCount == walk.saved.points.count + 1, "with the widget's fix since")
        #expect(await sharedStore.pendingFixes(for: walk.sessionID).isEmpty)
    }

    @Test("a stopped recording that lost its metadata is stopped again, and named as if for the first time")
    func lostStopIsAskedForAgain() async throws {
        let walk = try await interruptedWalk()
        let stopped = TrackJournal(directory: directory, clock: clock.read)
        try await stopped.reopenForAppending()
        try await stopped.finish(at: clock.now, customName: "Ridge", offeredTitle: "Schönau")
        try MetadataLoss.damaged.befall(stopped)
        let recorder = makeRecorder(photoStore: walk.photos.store)

        await recorder.recoverOpenSession()
        #expect(recorder.phase == .paused)
        #expect(try context.fetch(FetchDescriptor<Hike>()).allSatisfy(\.isRecording), "nothing saved it unasked")

        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        await question.ask()
        #expect(question.isAskingName)
        let offered = try #require(question.offeredTitle)
        await question.save()

        let hike = try #require(try ModelContext(container).fetch(FetchDescriptor<Hike>()).first)
        #expect(!hike.isRecording)
        #expect(hike.title == offered)
        #expect(hike.customName == nil)
        #expect(hike.route.map(\.timestamp) == walk.saved.points.map(\.timestamp))
        #expect(hike.route.map { $0.boundary == .paused } == [false, true, false])
    }

    @Test("a recording that was saved before it lost its metadata is not saved again")
    func savedWalkIsNotSavedAgain() async throws {
        let walk = try await interruptedWalk()
        try MetadataLoss.missing.befall(walk.journal)
        let draft = try Fixture.hike(walk.sessionID, in: context)
        draft.isRecording = false
        try context.save()
        let recorder = makeRecorder(photoStore: walk.photos.store)

        await recorder.recoverOpenSession()

        #expect(recorder.phase == .idle)
        let hikes = try ModelContext(container).fetch(FetchDescriptor<Hike>())
        #expect(hikes.map(\.id) == [walk.sessionID])
        #expect(hikes.first?.isRecording == false)
        #expect(!FileManager.default.fileExists(atPath: walk.journal.journalURL.path))
    }

    /// Only the journal's own file opens, so the walk could be made up from it.
    @Test("a recording whose metadata cannot be read yet waits for it, and goes on with its own pauses")
    func unreadableMetadataIsWaitedFor() async throws {
        let walk = try await interruptedWalk()
        try setPermissions(0, at: walk.journal.metadataURL)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()
        #expect(recorder.phase == .unreadableJournal())

        try setPermissions(0o600, at: walk.journal.metadataURL)
        recorder.retryRecovery()
        await recorder.settleAutomaticRecovery()

        #expect(recorder.phase == .recording)
        let session = try #require(try await recorder.journal?.loadSession())
        #expect(session.metadata.pausedIntervals == walk.saved.metadata.pausedIntervals)
    }

    @Test("a recording resumed after it lost its metadata goes on, and the next launch carries it on by itself")
    func lostMetadataIsWrittenAgain() async throws {
        let walk = try await interruptedWalk()
        try MetadataLoss.missing.befall(walk.journal)
        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()

        await recorder.resume()
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.634))
        await recorder.journalQueue.drain()
        try await recorder.journal?.close()

        let relaunched = makeRecorder(photoStore: walk.photos.store)
        await relaunched.recoverOpenSession()
        #expect(relaunched.phase == .recording)
        let points = try #require(try await relaunched.journal?.loadSession()).points
        #expect(points.map { $0.flags.contains(.resumed) } == [false, true, false, true])
    }

    /// As a build that wrote the metadata second could leave a Start.
    @Test("a recording the app ended in before its first fix comes back empty, and Stop ends it at once")
    func startWithoutMetadata() async throws {
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: UUID(), startedAt: clock.now)
        try await journal.close()
        try MetadataLoss.missing.befall(journal)
        let recorder = makeRecorder()

        await recorder.recoverOpenSession()

        #expect(recorder.phase == .paused)
        #expect(recorder.stats.pointCount == 0)
        #expect(await recorder.settledStopStep() == .endEmpty)
    }

    @Test("a Start that failed does not come back as a recording at the next launch")
    func failedStartStaysFailed() async throws {
        let refused = makeRecorder(openJournalHandle: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        await refused.start()
        guard case .failed = refused.phase else {
            Issue.record("precondition: the start failed, as \(refused.phase)")
            return
        }

        let relaunched = makeRecorder()
        await relaunched.recoverOpenSession()

        #expect(relaunched.phase == .idle)
        #expect(try ModelContext(container).fetch(FetchDescriptor<Hike>()).isEmpty)
    }
}
