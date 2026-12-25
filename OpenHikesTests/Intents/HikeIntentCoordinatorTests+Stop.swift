//
//  HikeIntentCoordinatorTests+Stop.swift
//  OpenHikesTests
//
//  Stop from Siri, Control Center and the watch. The rule is
//  ``RecordingStopStep``'s, pinned in `RecordingStopTests.swift`; these hold
//  the coordinator to acting on it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension HikeIntentCoordinatorTests {
    @Test("stopping saves the hike and reports what was walked")
    func stoppingSavesTheHike() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        source.walk(clock)

        let stopped = try await coordinator.stopRecording()

        guard case .saved(let hike) = stopped else {
            Issue.record("A walk with a line was not saved: \(stopped)")
            return
        }
        #expect(hike.distanceMeters > 0)
        await #expect(throws: HikeIntentFailure.noActiveRecording) {
            try await coordinator.currentRecording()
        }
        // Saved, not merely stopped: in the store, and no longer a draft.
        let saved = try await coordinator.lastOuting()
        #expect(saved.id == hike.id)
    }

    /// The recorder holds the session until the journal and the widget are
    /// cleaned up after the save.
    @Test("a recording is no longer under way once it is being saved")
    func aRecordingBeingSavedIsNotUnderWay() async throws {
        let coordinator = makeCoordinator()
        let report = try await coordinator.startRecording()
        source.walk(clock)
        let instance = try #require(recorder)
        #expect(instance.isUnderWay(report.sessionID))
        var sessionAtTheSave: UUID?
        var answers: [Bool] = []
        instance.recordingDidSave = { [weak instance] _ in
            guard let instance else { return }
            sessionAtTheSave = instance.sessionID
            answers.append(instance.isUnderWay(report.sessionID))
        }

        _ = try await coordinator.stopRecording()

        #expect(sessionAtTheSave == report.sessionID, "precondition: the recorder still held it")
        #expect(answers == [false])
        #expect(!instance.isUnderWay(report.sessionID))
    }

    @Test("stopping nothing is refused")
    func stoppingWithoutARecordingIsRefused() async {
        let coordinator = makeCoordinator()

        await #expect(throws: HikeIntentFailure.noActiveRecording) {
            try await coordinator.stopRecording()
        }
    }

    @Test("stopping a recording still finding GPS ends it")
    func stoppingARecordingWithNoFixEndsIt() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()

        let stopped = try await coordinator.stopRecording()

        #expect(stopped == .endedEmpty)
        #expect(recorder?.phase == .idle)
        #expect(try container.mainContext.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("stopping a recording with one point ends it, with no draft left")
    func stoppingAOnePointRecordingEndsIt() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        source.deliver(Fixture.fix(latitude: 47.63, at: clock.now))
        #expect(recorder?.currentHike != nil, "the draft a failed save left behind")

        let stopped = try await coordinator.stopRecording()

        #expect(stopped == .endedEmpty)
        #expect(recorder?.phase == .idle)
        await #expect(throws: HikeIntentFailure.noActiveRecording) {
            try await coordinator.currentRecording()
        }
        #expect(try container.mainContext.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("the control ends a recording stopped before its second fix")
    func controlEndsAnEmptyRecording() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.toggleHikeRecording(canPromptForLocation: false)
        source.deliver(Fixture.fix(latitude: 47.63, at: clock.now))

        let outcome = try await coordinator.toggleHikeRecording(canPromptForLocation: false)

        #expect(outcome == .completed)
        #expect(recorder?.phase == .idle)
        #expect(try container.mainContext.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("a recording with a place on it is left running")
    func stoppingKeepsARecordingHoldingAPlace() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        source.deliver(Fixture.fix(latitude: 47.63, at: clock.now))
        let draft = try #require(recorder?.currentHike)
        try HikePlaceChange.add(
            TrailPlace(latitude: 47.63, longitude: 12.86, symbol: .viewpoint),
            to: draft,
            in: container.mainContext
        )

        await #expect(throws: HikeIntentFailure.recordingNeedsDiscardChoice) {
            try await coordinator.stopRecording()
        }

        #expect(recorder?.phase == .recording)
        #expect(recorder?.currentHike?.places.count == 1)
        #expect(source.stopCount == 0, "the GPS is still on")
    }

    @Test("a recording that cannot be read is left running, and the next Stop ends it")
    func stoppingKeepsARecordingThatCannotBeRead() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        source.deliver(Fixture.fix(latitude: 47.63, at: clock.now))
        let path = try #require(recorder?.journal).journalURL.path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)

        await #expect(throws: HikeIntentFailure.couldNotReadRecording) {
            try await coordinator.stopRecording()
        }
        #expect(recorder?.phase == .recording)
        #expect(source.stopCount == 0, "the GPS is still on")

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(try await coordinator.stopRecording() == .endedEmpty)
    }

    @Test("a Stop while another is counting the walk's fixes is told to wait")
    func stoppingWhileAnotherStopCountsIsRefused() async throws {
        let coordinator = makeCoordinator()
        _ = try await coordinator.startRecording()
        source.deliver(Fixture.fix(latitude: 47.63, at: clock.now))
        let counting = try #require(recorder)
        counting.isSettlingStop = true

        await #expect(throws: HikeIntentFailure.busyFinishing) {
            try await coordinator.stopRecording()
        }

        #expect(counting.phase == .recording)
    }
}
