//
//  TemporaryStorageRecordingTests+ThrownAway.swift
//  OpenHikesTests
//
//  A recording discarded on such a launch, or deleted once it is finished,
//  and the discards that come too late to take one.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension TemporaryStorageRecordingTests {
    @Test("a recording discarded there is gone, and the next launch clears its draft and photographs")
    func discardTakesTheWalk() async throws {
        try await interruptedWalk()
        let there = try await open(on: .temporaryStorage)
        await there.discard()
        #expect(!journalIsThere)

        let next = try await open(on: .savedHikes)

        #expect(next.phase == .idle)
        #expect(try savedHikes().isEmpty)
        await settleDelegateHop(until: "the draft's photograph to go") {
            HikePhotoImportTests.fileCount(in: self.photos.store.directory) == 0
        }
    }

    @Test("a discard question left up from the recording takes nothing of the finished walk")
    func lateDiscardTakesNothing() async throws {
        let (there, id) = try await finishedWalk(.takenUpRunning)

        await there.discard()

        #expect(journalIsThere)
        #expect(try hikes(of: there).map(\.id) == [id])
    }

    /// Both answers can be under way at once: the question is still on the
    /// phone when the watch stops the recording. The journal's queue is held,
    /// so that the first has not reached the journal when the second is given.
    @Test("a discard while Stop is saving takes nothing", arguments: Launch.allCases)
    func discardDuringStopTakesNothing(_ launch: Launch) async throws {
        let id = try await interruptedWalk()
        let there = try await open(on: launch)
        let (held, release) = AsyncStream<Void>.makeStream()
        there.journalQueue.enqueue { for await _ in held { /* held */ } }
        let stop = Task { try await there.stop(customName: Self.name).id }
        await settleDelegateHop(until: "Stop to begin") { there.phase == .saving }
        let discard = Task { await there.discard() }
        await settleDelegateHop()
        release.finish()
        await discard.value

        #expect(try await stop.value == id)
        #expect(journalIsThere == (launch == .temporaryStorage))
        _ = try await open(on: .savedHikes)
        #expect(try savedHikes().map(\.customName) == [Self.name])
    }

    @Test("a Stop while the recording is being discarded saves nothing", arguments: Launch.allCases)
    func stopDuringDiscardSavesNothing(_ launch: Launch) async throws {
        try await interruptedWalk()
        let there = try await open(on: launch)
        let (held, release) = AsyncStream<Void>.makeStream()
        there.journalQueue.enqueue { for await _ in held { /* held */ } }
        let discard = Task { await there.discard() }
        await settleDelegateHop(until: "the discard to begin") { there.isDiscarding }
        let stop = Task { try await there.stop().id }
        await settleDelegateHop()
        #expect(there.phase == .recording)
        release.finish()

        await #expect(throws: RecordingFailure.self) { try await stop.value }
        await discard.value
        #expect(there.phase == .idle)
        #expect(there.keptForNextLaunch == nil)
        #expect(try hikes(of: there).isEmpty)
        #expect(!journalIsThere)
    }

    @Test("a finished walk deleted there does not come back, and makes room for a recording")
    func deletedWalkStaysDeleted() async throws {
        let (there, id) = try await finishedWalk(.takenUpRunning)
        try HikeDeletion.delete(try hikes(of: there), store: photos.store, workouts: workouts)
        await there.discardKeptWalk(ofDeletedHike: UUID())
        #expect(journalIsThere, "another hike's deletion")

        await there.discardKeptWalk(ofDeletedHike: id)
        #expect(!journalIsThere)
        _ = try await open(on: .savedHikes)
        #expect(try savedHikes().isEmpty)

        let starts = source.startCount
        await there.start()
        #expect(source.startCount == starts + 1)
    }

    /// The refusal would name a hike that is not in the list any more.
    @Test("a deleted walk whose journal could not be removed does not hold the next recording back")
    func failedRemovalMakesRoom() async throws {
        let (there, id) = try await finishedWalk(.takenUpRunning)
        try HikeDeletion.delete(try hikes(of: there), store: photos.store, workouts: workouts)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        await there.discardKeptWalk(ofDeletedHike: id)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        #expect(journalIsThere)

        await there.start()

        #expect(there.phase == .waitingForFix)
        #expect(there.sessionID != id)
    }

    /// The saved hike has the copy's id, and Health finds a workout by it.
    @Test("deleting the copy of a saved walk there asks Health for nothing")
    func deletingTheCopyLeavesTheWorkout() async throws {
        let (there, _) = try await finishedWalk(.alreadyEnded)
        // Once a workout is written, a copy that had one would be marked.
        _ = try await open(on: .savedHikes)
        await settleDelegateHop(until: "the saved walk's workout to be written") { !self.workouts.written.isEmpty }
        try HikeDeletion.delete(try hikes(of: there), store: photos.store, workouts: workouts)

        // Asked for the next one, so that it would have been asked for that.
        let context = there.container.mainContext
        let exported = Fixture.hike(in: context)
        let exportedID = exported.id
        try HikeLocalState.forHike(exportedID, in: context).wroteToHealth = true
        try context.save()
        try HikeDeletion.delete([exported], store: photos.store, workouts: workouts)
        await settleDelegateHop(until: "Health to be asked for the next workout") {
            self.workouts.deleted.contains(exportedID)
        }
        #expect(workouts.deleted == [exportedID])
    }
}
