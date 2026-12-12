//
//  HikeWorkoutExportCommitTests.swift
//  OpenHikesTests
//
//  A recording's hike and the workout it owes Health, saved in one commit
//  (#1990, and the review of #2001).
//
//  The line was filed in a save of its own straight after the hike's. Nothing
//  suspends between the two, but a process can still be ended there, and a
//  hike committed without its filing owed Health nothing: the next launch's
//  recovery finds the hike saved and writes nothing, and the retry at the
//  return to the foreground finds nothing owed. So the line is staged in the
//  context before the hike's save and committed with it, on both of Stop's
//  paths — finishing the draft and saving a hike that has none — and a save
//  that is refused takes it back with the hike.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Hike Health export commit")
struct HikeWorkoutExportCommitTests {
    private typealias Harness = HikeHealthExportTests.Harness

    private static let startedAt = Date(timeIntervalSince1970: 1_757_000_000)

    /// Stop's two paths into the store.
    enum Path: CaseIterable, Sendable {
        /// The draft the recording wrote into, finished.
        case draft
        /// A hike inserted at Stop, when there is no draft to finish.
        case newHike
    }

    @Test("the save that keeps a recording files the workout it owes Health", arguments: Path.allCases)
    func theHikeAndItsWorkoutAreOneCommit(path: Path) async throws {
        let sessionID = UUID()
        let log = CommitLog(hikeID: sessionID)
        let harness = try Self.harness(saveModelContext: log.save)
        if path == .draft { try Self.insertDraft(sessionID, in: harness) }

        let hike = try harness.persist(sessionID: sessionID)

        let saved = log.commits.first(where: \.isSaved)
        let commit = try #require(saved, "the hike was committed")
        #expect(commit.owedFiling != nil, "a process ended at this commit still owes Health the walk")
        #expect(commit.owedRoute == hike.route)
        await Self.settle(hike, on: harness)
        #expect(harness.writer.written.count == 1)
        #expect(Self.isOwed(hike, on: harness) == false)
    }

    /// A process ended at the hike's commit runs nothing after it. The next
    /// launch's recovery finds the hike saved, and only the retry can still
    /// write it.
    @Test("a recording whose process ended at its save is written at the next foreground", arguments: Path.allCases)
    func aProcessEndedAtTheSaveStillOwesTheWorkout(path: Path) async throws {
        let sessionID = UUID()
        let end = ProcessEnd()
        let harness = try Self.harness(saveModelContext: end.save)
        if path == .draft { try Self.insertDraft(sessionID, in: harness) }

        #expect(throws: RecordingFailure.self) {
            _ = try harness.persist(sessionID: sessionID)
        }
        // What the process held goes with it: the store keeps the commit.
        harness.context.rollback()
        end.hasEnded = false
        let recovered = try harness.persist(sessionID: sessionID)
        #expect(recovered.id == sessionID)
        #expect(!recovered.isRecording, "precondition: the recovery found the hike saved")
        await Self.settle(recovered, on: harness)
        #expect(harness.writer.written.isEmpty, "the recovery writes nothing of a hike already saved")

        await Self.retry(on: harness)

        #expect(harness.writer.written.count == 1)
        #expect(harness.writer.written.first?.route == recovered.route)
        #expect(harness.writer.deletedToReplace.isEmpty, "Health was asked nothing before the process ended")
        #expect(Self.isOwed(recovered, on: harness) == false)
    }

    /// A refused save leaves a draft that can still be saved, and its
    /// sidecar as it was: a filing left behind would be committed by the
    /// next save of the context, and the retry would write a walk the
    /// library does not hold.
    @Test("a refused save takes the filing back with the hike", arguments: Path.allCases)
    func aRefusedSaveOwesNothing(path: Path) async throws {
        let sessionID = UUID()
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [1])
        let harness = try Self.harness(saveModelContext: saver.save)
        if path == .draft { try Self.insertDraft(sessionID, in: harness) }

        #expect(throws: RecordingFailure.self) {
            _ = try harness.persist(sessionID: sessionID)
        }

        let state = HikeLocalState.existing(for: sessionID, in: harness.context)
        #expect(state?.owedWorkoutFiling == nil)
        #expect(state?.owedWorkoutRoute.isEmpty ?? true)
        switch path {
        case .draft: #expect(state?.ownsRecordingDraft == true, "the draft keeps its claim")
        case .newHike: #expect(state == nil, "no sidecar for a hike that was not kept")
        }
        let hike = try harness.persist(sessionID: sessionID)
        await Self.settle(hike, on: harness)
        #expect(harness.writer.written.count == 1)
        #expect(harness.writer.deletedToReplace.isEmpty)
        #expect(Self.isOwed(hike, on: harness) == false)
    }

    // MARK: - Harness

    private static func harness(
        saveModelContext: @escaping (ModelContext) throws -> Void
    ) throws -> Harness {
        try Harness(
            savesToHealth: .on,
            startedAt: startedAt,
            weather: .idle,
            pausedSeconds: 0,
            saveModelContext: saveModelContext
        )
    }

    /// The draft a recording writes into from its first fix, claimed by
    /// this device, as `HikeRecorder.ensureRecordingHike` leaves it.
    private static func insertDraft(_ sessionID: UUID, in harness: Harness) throws {
        let draft = Hike(
            title: "Morning Hike",
            distanceMeters: 0,
            id: sessionID,
            date: startedAt,
            route: [],
            isRecording: true
        )
        harness.context.insert(draft)
        draft.ownsRecordingDraft = true
        try harness.context.save()
    }

    /// Waits for everything asked of Health for `hike` so far.
    private static func settle(_ hike: Hike, on harness: Harness) async {
        await harness.recorder.workoutQueue.enqueue(for: hike.id) { /* a turn behind the export */ }.value
    }

    /// What a return to the foreground makes, waited for.
    private static func retry(on harness: Harness) async {
        guard let health = RouteEditWorkout.Health(
            recorder: harness.recorder,
            container: harness.context.container,
            defaults: harness.defaults
        ) else {
            Issue.record("the harness's recorder has a writer")
            return
        }
        for task in RouteEditWorkout.retryOwed(through: health) {
            await task.value
        }
    }

    /// Whether `hike` owes Health a workout, as the store has it.
    private static func isOwed(_ hike: Hike, on harness: Harness) -> Bool {
        HikeLocalState.existing(for: hike.id, in: ModelContext(harness.context.container))?
            .owedWorkoutFiling != nil
    }
}

/// Saves, and reads back after each commit what the store holds of one
/// hike: what a process ended right after that commit would leave.
@MainActor
private final class CommitLog {
    struct Commit {
        /// Whether the hike is in the store and no longer a draft.
        let isSaved: Bool
        let owedFiling: UUID?
        let owedRoute: [RouteCoordinate]
    }

    private let hikeID: UUID
    private(set) var commits: [Commit] = []

    init(hikeID: UUID) {
        self.hikeID = hikeID
    }

    func save(_ context: ModelContext) throws {
        try context.save()
        let store = ModelContext(context.container)
        let id = hikeID
        let hike = try store.fetch(FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })).first
        let state = try HikeLocalState.fetchExisting(for: id, in: store)
        commits.append(Commit(
            isSaved: hike.map { !$0.isRecording } ?? false,
            owedFiling: state?.owedWorkoutFiling,
            owedRoute: state?.owedWorkoutRoute ?? []
        ))
    }
}

/// Commits, and then ends the process: nothing after the save runs. Throws
/// so that the caller's code after the save does not run either, which is
/// as near as a hosted test comes to a process killed at that line.
@MainActor
private final class ProcessEnd {
    var hasEnded = true

    func save(_ context: ModelContext) throws {
        try context.save()
        if hasEnded { throw InjectedPersistenceError() }
    }
}
