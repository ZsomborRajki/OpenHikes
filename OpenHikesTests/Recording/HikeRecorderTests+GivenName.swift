//
//  HikeRecorderTests+GivenName.swift
//  OpenHikesTests
//
//  A recording whose draft the hiker renames on another device, and what each
//  way of ending it leaves the hike called. A launch on temporary storage is
//  in `TemporaryStorageRecordingTests.swift`.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeRecorderTests {
    nonisolated private static let given = "Ridge with Anna"
    nonisolated private static let typed = "Summit Day"
    private static let trailhead = 47.63
    private static let stride = 0.001

    /// What the store has the hike called, and whether it is a hike yet.
    private struct Stored: Equatable {
        let customName: String?
        let title: String
        let isRecording: Bool
    }

    private func stored(_ id: UUID) throws -> Stored {
        let fresh = ModelContext(container)
        let hike = try Fixture.hike(id, in: fresh)
        return Stored(customName: hike.customName, title: hike.title, isRecording: hike.isRecording)
    }

    /// As the hiker's other device sends one: saved by a context of the
    /// mirroring's own.
    private func renameElsewhere(_ id: UUID) throws {
        let elsewhere = ModelContext(container)
        try Fixture.hike(id, in: elsewhere).customName = Self.given
        try elsewhere.save()
    }

    /// A walk along a trail, whose name the app offers, and its draft's id.
    private func trailWalk(_ recorder: HikeRecorder) async throws -> (id: UUID, offered: String) {
        await recorder.start()
        walk(recorder, to: Self.trailhead, on: "Ridge Path")
        walk(recorder, to: Self.trailhead + Self.stride, on: "Ridge Path")
        return (try #require(recorder.currentHike?.id), try #require(await recorder.suggestedTitle()))
    }

    /// Siri, Control Center and the watch.
    @Test("a Stop that asks for no name keeps the one given on another device")
    func stopWithNoQuestionKeepsTheGivenName() async throws {
        let recorder = makeRecorder()
        let (id, offered) = try await trailWalk(recorder)
        try renameElsewhere(id)

        let hike = try await recorder.stop()

        #expect(hike.displayTitle == Self.given)
        #expect(try stored(id) == Stored(customName: Self.given, title: offered, isRecording: false))
    }

    @Test(
        "Stop's question opens with the name given on another device, and only another name replaces it",
        arguments: [(nil, given), ("", given), (typed, typed)] as [(String?, String)]
    )
    func questionOffersTheGivenName(field: String?, kept: String) async throws {
        let recorder = makeRecorder()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        let (id, offered) = try await trailWalk(recorder)
        try renameElsewhere(id)

        await question.ask()
        #expect(question.offeredTitle == Self.given)
        #expect(question.nameDraft == Self.given)
        if let field { question.nameDraft = field }
        await question.save()

        #expect(try stored(id) == Stored(customName: kept, title: offered, isRecording: false))
    }

    @Test(
        "a name that arrives while Stop's question is up stays unless the hiker types one",
        arguments: [(nil, given), (typed, typed)] as [(String?, String)]
    )
    func nameArrivesUnderTheQuestion(field: String?, kept: String) async throws {
        let recorder = makeRecorder()
        let question = RecordingStopQuestion(recorder: recorder, endings: EventFeed())
        let (id, offered) = try await trailWalk(recorder)
        await question.ask()
        #expect(question.nameDraft == offered)

        try renameElsewhere(id)
        if let field { question.nameDraft = field }
        await question.save()

        #expect(try stored(id) == Stored(customName: kept, title: offered, isRecording: false))
    }

    @Test("a refused save leaves the given name as it was, for the retry to keep or replace", arguments: [nil, typed])
    func refusedSavePutsTheGivenNameBack(typed: String?) async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let (id, _) = try await trailWalk(recorder)
        try renameElsewhere(id)

        await #expect(throws: RecordingFailure.self) { _ = try await recorder.stop(customName: typed) }
        #expect(recorder.canRetrySave)
        #expect(recorder.currentHike?.customName == Self.given)
        #expect(recorder.currentHike?.isRecording == true)

        _ = try await recorder.retrySave()
        #expect(try stored(id).customName == typed ?? Self.given)
    }

    /// The refused save leaves the draft with unsaved changes, until the
    /// context's autosave.
    @Test("a name that arrives between a refused save and its retry stays", arguments: [false, true])
    func nameArrivesBeforeTheRetry(afterAnAutosave: Bool) async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let (id, _) = try await trailWalk(recorder)
        await #expect(throws: RecordingFailure.self) { _ = try await recorder.stop() }
        #expect(container.mainContext.hasChanges)
        if afterAnAutosave { try container.mainContext.save() }
        try renameElsewhere(id)

        let hike = try await recorder.retrySave()

        #expect(hike.displayTitle == Self.given)
        #expect(try stored(id).customName == Self.given)
    }

    /// Stopped, and the app ended before the save. What Stop was told waits in
    /// the journal.
    @Test("the launch that saves a stopped walk keeps the given name unless one was typed", arguments: [nil, typed])
    func recoveredStopKeepsTheGivenName(typed: String?) async throws {
        let walk = try await interruptedWalk()
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.reopenForAppending()
        try await journal.finish(at: clock.now, customName: typed, offeredTitle: "Schönau")
        try renameElsewhere(walk.sessionID)

        let recorder = makeRecorder(photoStore: walk.photos.store)
        await recorder.recoverOpenSession()

        #expect(recorder.phase == .idle)
        #expect(
            try stored(walk.sessionID)
                == Stored(customName: typed ?? Self.given, title: "Schönau", isRecording: false)
        )
    }
}
