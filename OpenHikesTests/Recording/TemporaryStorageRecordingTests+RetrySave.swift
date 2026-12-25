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
    private typealias Press = @MainActor (RecordingStopQuestion) async -> Void

    @Test("Retry Save while the recording is being discarded saves nothing", arguments: Launch.allCases)
    func retrySaveDuringDiscardSavesNothing(_ launch: Launch) async throws {
        let (there, id) = try await refusedWalk(on: launch)

        let endings = await endingsSent(pressingDuringDiscardOf: there) { await $0.retrySave() }

        #expect(endings == [.recordingDiscarded(hikeID: id)])
        #expect(there.phase == .idle)
        #expect(there.keptForNextLaunch == nil)
        #expect(try hikes(of: there).isEmpty)
        #expect(!journalIsThere)
    }

    @Test("a second discard while the recording is being discarded is refused", arguments: Launch.allCases)
    func secondDiscardIsRefused(_ launch: Launch) async throws {
        let (there, id) = try await refusedWalk(on: launch)

        let endings = await endingsSent(pressingDuringDiscardOf: there) { await $0.discard() }

        #expect(endings == [.recordingDiscarded(hikeID: id)])
        #expect(!journalIsThere)
    }

    @Test("a discard the disk refuses leaves the walk for Retry Save", arguments: Launch.allCases)
    func refusedDiscardLeavesRetrySave(_ launch: Launch) async throws {
        let (there, id) = try await refusedWalk(on: launch)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        let endings = await endingsSent(pressingDuringDiscardOf: there) { await $0.retrySave() }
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

        let endings = await endingsSent(
            from: there,
            pressing: { await $0.retrySave() },
            heldIn: there.sharedStateQueue,
            once: { there.phase == .saving },
            then: { await $0.discard() }
        )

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

    /// The discard is held before the journal's removal.
    private func endingsSent(
        pressingDuringDiscardOf recorder: HikeRecorder,
        _ second: @escaping Press
    ) async -> [ActivityEnding] {
        await endingsSent(
            from: recorder,
            pressing: { await $0.discard() },
            heldIn: recorder.journalQueue,
            once: { recorder.isDiscarding },
            then: second
        )
    }

    /// What the sheet is told when `second` is pressed with `first` under way
    /// and held in `queue`, and `first` is then let go.
    ///
    /// `second` has to be answered while `first` is held, which a press that is
    /// refused is. The endings are read up to one sent after both.
    private func endingsSent(
        from recorder: HikeRecorder,
        pressing first: @escaping Press,
        heldIn queue: SerialAsyncQueue,
        once isUnderWay: @escaping @MainActor () -> Bool,
        then second: @escaping Press
    ) async -> [ActivityEnding] {
        let feed = EventFeed<ActivityEnding>()
        let sent = FeedReader(feed.events())
        let question = RecordingStopQuestion(recorder: recorder, endings: feed)
        question.confirmDiscard()
        let gate = TestGate()
        queue.enqueue { await gate.wait() }

        let held = Task { await first(question) }
        await settleDelegateHop(until: "the first press to be under way") { isUnderWay() }
        var isAnswered = false
        let refused = Task {
            await second(question)
            isAnswered = true
        }
        await settleDelegateHop(until: "the second press to be answered") { isAnswered }
        gate.open()
        await held.value
        await refused.value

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
