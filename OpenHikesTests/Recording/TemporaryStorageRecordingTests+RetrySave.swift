//
//  TemporaryStorageRecordingTests+RetrySave.swift
//  OpenHikesTests
//
//  *Retry Save* and *Discard* pressed one on top of the other, after a save
//  that was refused. Whichever came first is what happens to the walk, and all
//  that the sheet is told.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension TemporaryStorageRecordingTests {
    @Test("Retry Save while the recording is being discarded saves nothing", arguments: Launch.allCases)
    func retrySaveDuringDiscardSavesNothing(_ launch: Launch) async throws {
        let (there, id) = try await refusedWalk(on: launch)

        let endings = await retrySaveDuringDiscard(there)

        #expect(endings == [.recordingDiscarded(hikeID: id)])
        #expect(there.phase == .idle)
        #expect(there.keptForNextLaunch == nil)
        #expect(try hikes(of: there).isEmpty)
        #expect(!journalIsThere)
    }

    @Test("a discard the disk refuses leaves the walk for Retry Save", arguments: Launch.allCases)
    func refusedDiscardLeavesRetrySave(_ launch: Launch) async throws {
        let (there, id) = try await refusedWalk(on: launch)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        let endings = await retrySaveDuringDiscard(there)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        #expect(endings.isEmpty)
        #expect(there.canRetrySave)
        #expect(try await there.retrySave().id == id)
        try await expectSavedForGood(by: launch)
    }

    /// The retried save is held where it has the hike and not yet the journal.
    @Test("a discard while Retry Save is saving takes nothing", arguments: Launch.allCases)
    func discardDuringRetrySaveTakesNothing(_ launch: Launch) async throws {
        let (there, id) = try await refusedWalk(on: launch)
        let gate = TestGate()
        there.sharedStateQueue.enqueue { await gate.wait() }

        let endings = await endingsSent(from: there) { question in
            let retry = Task { await question.retrySave() }
            await settleDelegateHop(until: "Retry Save to begin") { there.phase == .saving }
            let discard = Task { await question.discard() }
            await settleDelegateHop()
            gate.open()
            await retry.value
            await discard.value
        }

        #expect(endings == [.recordingSaved(hikeID: id)])
        try await expectSavedForGood(by: launch)
    }

    // MARK: - Steps

    /// A launch whose Stop could not save the walk, and offers both.
    private func refusedWalk(on launch: Launch) async throws -> (recorder: HikeRecorder, id: UUID) {
        let id = try await interruptedWalk()
        var isRefusing = false
        let recorder = try await open(
            on: launch,
            sharedStateStore: StubRecordingSharedStateStore(),
            saveModelContext: { context in
                if isRefusing { throw InjectedPersistenceError() }
                try context.save()
            }
        )
        isRefusing = true
        await #expect(throws: RecordingFailure.self) { _ = try await recorder.stop(customName: Self.name) }
        isRefusing = false
        try #require(recorder.canRetrySave)
        return (recorder, id)
    }

    /// Presses *Retry Save* while a confirmed *Discard* is held before the
    /// journal's removal, and answers with what the sheet was told.
    private func retrySaveDuringDiscard(_ recorder: HikeRecorder) async -> [ActivityEnding] {
        let gate = TestGate()
        recorder.journalQueue.enqueue { await gate.wait() }
        return await endingsSent(from: recorder) { question in
            let discard = Task { await question.discard() }
            await settleDelegateHop(until: "the discard to begin") { recorder.isDiscarding }
            var isAnswered = false
            let retry = Task {
                await question.retrySave()
                isAnswered = true
            }
            await settleDelegateHop(until: "Retry Save to be answered") { isAnswered }
            gate.open()
            await retry.value
            await discard.value
        }
    }

    /// What the card's question tells the sheet during `presses`, read up to an
    /// ending sent after them.
    private func endingsSent(
        from recorder: HikeRecorder,
        during presses: (RecordingStopQuestion) async -> Void
    ) async -> [ActivityEnding] {
        let feed = EventFeed<ActivityEnding>()
        let sent = FeedReader(feed.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: feed)
        question.confirmDiscard()
        await presses(question)
        let last = ActivityEnding.recordingDiscarded(hikeID: nil)
        feed.send(last)
        await settleDelegateHop(until: "every ending to be read") { sent.received.last == last }
        return sent.received.dropLast()
    }

    private func expectSavedForGood(by launch: Launch) async throws {
        #expect(journalIsThere == (launch == .temporaryStorage))
        _ = try await open(on: .savedHikes)
        #expect(try savedHikes().map(\.customName) == [Self.name])
        #expect(!journalIsThere)
    }
}
