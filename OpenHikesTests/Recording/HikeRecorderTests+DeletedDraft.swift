//
//  HikeRecorderTests+DeletedDraft.swift
//  OpenHikesTests
//
//  A recording whose draft another device deleted. The walk is in this phone's
//  journal, so Stop saves it all the same, as one hike.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeRecorderTests {
    private static let tileKey = "osm/16/34567/22345"
    private static let latitudes = (start: 47.63, end: 47.631)

    /// A walk with a line under way, with a tile saved for it. Its draft was
    /// the first save, and nothing here makes another through the recorder.
    private func walk(_ recorder: HikeRecorder) async throws -> UUID {
        await recorder.start()
        source.deliver(fix(latitude: Self.latitudes.start))
        clock.advance(by: 60)
        source.deliver(fix(latitude: Self.latitudes.end))
        let draft = try #require(recorder.currentHike)
        draft.autoSavedTileKeys = [Self.tileKey]
        try container.mainContext.save()
        return draft.id
    }

    /// By a context of its own, as iCloud's import does.
    private func deleteElsewhere(_ hikeID: UUID) throws {
        let elsewhere = ModelContext(container)
        elsewhere.delete(try Fixture.hike(hikeID, in: elsewhere))
        try elsewhere.save()
    }

    /// Read from a context of its own: one hike, with its line, its walk and
    /// what this phone kept for the recording.
    private func expectSavedOnce(_ hikeID: UUID, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let store = ModelContext(container)
        let hikes = try store.fetch(FetchDescriptor<Hike>())
        #expect(hikes.map(\.id) == [hikeID], sourceLocation: sourceLocation)
        #expect(hikes.map(\.isRecording) == [false], sourceLocation: sourceLocation)
        let line = hikes.first?.route.map(\.latitude)
        #expect(line == [Self.latitudes.start, Self.latitudes.end], sourceLocation: sourceLocation)
        let walks = try store.fetch(FetchDescriptor<HikeWalk>())
        #expect(walks.map(\.hikeID) == [hikeID], sourceLocation: sourceLocation)
        #expect(walks.map(\.hike?.id) == [hikeID], sourceLocation: sourceLocation)
        let states = try store.fetch(FetchDescriptor<HikeLocalState>())
        #expect(states.map(\.hikeID) == [hikeID], sourceLocation: sourceLocation)
        #expect(states.map(\.autoSavedTileKeys) == [[Self.tileKey]], sourceLocation: sourceLocation)
    }

    @Test("a recording whose draft was deleted on another device is saved as one hike, with its walk")
    func aDeletedDraftIsSaved() async throws {
        let recorder = makeRecorder()
        let id = try await walk(recorder)
        try deleteElsewhere(id)

        let hike = try await recorder.stop(customName: "Ridge")

        #expect(hike.id == id)
        #expect(hike.customName == "Ridge")
        #expect(hike.distanceMeters > 0)
        try expectSavedOnce(id)
        #expect(recorder.phase == .idle)
        #expect(try await recorder.journal?.loadSession() == nil, "nothing is left to save the walk from again")
    }

    /// The second save makes the draft again, and the third finishes it.
    @Test("a refused save of a deleted draft leaves no second hike, and Retry Save makes one", arguments: [2, 3])
    func aRefusedSaveOfADeletedDraftIsRetried(refusedSave: Int) async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [refusedSave])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let id = try await walk(recorder)
        try deleteElsewhere(id)

        await #expect(throws: RecordingFailure.self) { _ = try await recorder.stop() }

        #expect(recorder.canRetrySave)
        // As the context's autosave does, with whatever the refusal left.
        try container.mainContext.save()
        let store = ModelContext(container)
        let left = try store.fetch(FetchDescriptor<Hike>())
        #expect(left.map(\.isRecording) == (refusedSave == 2 ? [] : [true]), "nothing, or a draft to finish")
        #expect(try store.fetchCount(FetchDescriptor<HikeWalk>()) == 0)

        #expect(try await recorder.retrySave().id == id)
        try expectSavedOnce(id)
    }

    /// The refusal leaves the draft with unsaved changes, and a fetch goes on
    /// finding it once it is deleted.
    @Test("a draft deleted between a refused save and Retry Save is still saved")
    func aDraftDeletedBeforeTheRetryIsSaved() async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let id = try await walk(recorder)
        await #expect(throws: RecordingFailure.self) { _ = try await recorder.stop() }
        #expect(recorder.currentHike?.hasChanges == true, "precondition: no autosave came between")
        try deleteElsewhere(id)

        #expect(try await recorder.retrySave().id == id)

        try expectSavedOnce(id)
        #expect(recorder.phase == .idle)
    }

    /// As a second phone restored from the same backup can: the deleted draft
    /// is still found here beside the hike it finished.
    @Test("Retry Save keeps the hike another device finished in the deleted draft's place")
    func aHikeFinishedElsewhereIsKept() async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        let id = try await walk(recorder)
        await #expect(throws: RecordingFailure.self) { _ = try await recorder.stop() }
        try deleteElsewhere(id)
        let elsewhere = ModelContext(container)
        elsewhere.insert(Hike(title: "Finished elsewhere", distanceMeters: 1, id: id))
        try elsewhere.save()

        #expect(try await recorder.retrySave().title == "Finished elsewhere")

        let store = ModelContext(container)
        #expect(try store.fetch(FetchDescriptor<Hike>()).map(\.title) == ["Finished elsewhere"])
        #expect(try store.fetchCount(FetchDescriptor<HikeWalk>()) == 0, "its walk comes with it, from its own device")
    }
}
