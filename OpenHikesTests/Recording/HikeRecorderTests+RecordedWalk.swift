//
//  HikeRecorderTests+RecordedWalk.swift
//  OpenHikesTests
//
//  What a saved recording leaves in its own History. A recorded hike used to
//  have nothing to show there — the segment exists for walks along a trail,
//  and the recording that *made* the trail was not one of them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

extension HikeRecorderTests {

    /// Read from a context of its own, so what is asserted is the row the
    /// store accepted rather than a pending edit in the recorder's.
    private func storedWalks() throws -> [HikeWalk] {
        try ModelContext(container).fetch(FetchDescriptor<HikeWalk>())
    }

    @Test("a saved recording writes down the walk it was")
    func savingARecordingWritesItsWalk() async throws {
        let recorder = makeRecorder()
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))

        recorder.pause()
        clock.advance(by: 300)
        await recorder.resume()
        source.deliver(fix(latitude: 47.6312))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.632))

        let hike = try await recorder.stop()
        let walks = try storedWalks()
        let walk = try #require(walks.first)

        #expect(walks.count == 1)
        #expect(walk.hikeID == hike.id)
        #expect(walk.hike?.id == hike.id)
        // The whole of the line, because the line is what the walk drew.
        #expect(walk.coveredFraction == 1)
        #expect(walk.endReason == .recorded)
        // Seven minutes on the clock, five of them paused.
        #expect(walk.activeSeconds == 120)
        #expect(walk.startedAt == hike.date)

        // The scale the summary draws the stretches on — see
        // ``PreparedRecording/routeLengthMeters``.
        let profileLength = RouteProfile(route: hike.route).totalDistanceMeters
        #expect(walk.routeDistanceMeters.isApproximatelyEqual(to: profileLength, absoluteTolerance: 0.01))
        // And the line it draws them along: the one the hike was saved with,
        // or a fresh recording's Show on Map would say the trail had changed.
        #expect(walk.isAlong(revision: TrailWalkRecord.routeRevision(of: hike.route)))
    }

    /// The row and the finalized hike are one commit. A store that refuses it
    /// has to leave neither behind, or a retry would write the walk twice.
    @Test("a refused save leaves no walk, and the retry writes exactly one")
    func aRefusedSaveLeavesNoWalk() async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))

        await #expect(throws: RecordingFailure.self) {
            _ = try await recorder.stop()
        }
        let afterRefusal = try storedWalks()
        #expect(afterRefusal.isEmpty)

        let hike = try await recorder.retrySave()
        let walks = try storedWalks()

        #expect(walks.count == 1)
        #expect(walks.first?.hikeID == hike.id)
        #expect(walks.first?.endReason == .recorded)
    }

    /// What keeps the walk session from starting a second walk along the
    /// line — see ``TrailWalkSession/recordingDidSave(hikeID:)``. Said only
    /// for a save that landed: a refused one leaves the draft a draft.
    @Test("a save, and only a save that landed, reports the saved hike")
    func savingReportsTheSavedHike() async throws {
        let saver = ScriptedModelContextSaver(failedSaveNumbers: [2])
        let recorder = makeRecorder(saveModelContext: saver.save)
        var reported: [UUID] = []
        recorder.recordingDidSave = { reported.append($0) }
        await recorder.start()
        source.deliver(fix(latitude: 47.63))
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.631))

        await #expect(throws: RecordingFailure.self) {
            _ = try await recorder.stop()
        }
        #expect(reported.isEmpty)

        let hike = try await recorder.retrySave()

        #expect(reported == [hike.id])
    }

    /// A recording found open at launch and left paused until the hiker resumes
    /// it or stops it.
    ///
    /// The journal knows nothing about that wait: `finishRecovery` moves to
    /// `.paused` / `.needsDecision` without writing a pause interval, and no
    /// interval could exist at all for the stretch between the process being
    /// killed and the relaunch that found the journal. Measured on the clock
    /// minus the journal's own pauses, this walk of one minute reported an
    /// hour and eleven minutes of walking — see
    /// ``PreparedRecording/recordedSeconds``.
    @Test("time a recovered recording waits for the hiker is not walking")
    func recoveredSessionDoesNotBankItsWaitAsActiveTime() async throws {
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: UUID(), startedAt: clock.now)
        try await journal.append(
            RecordingPoint(
                latitude: 47.63,
                longitude: 12.86,
                timestamp: clock.now,
                horizontalAccuracy: 8
            )
        )
        clock.advance(by: 60)
        try await journal.append(
            RecordingPoint(
                latitude: 47.631,
                longitude: 12.86,
                timestamp: clock.now,
                horizontalAccuracy: 8
            )
        )
        try await journal.close()

        // Ten minutes dead, then an hour waiting for the hiker: too old to
        // resume automatically, so the hiker is asked.
        clock.advance(by: 600)
        let recorder = makeRecorder()
        await recorder.recoverOpenSession()
        #expect(recorder.phase == .paused)
        #expect(source.startCount == 0)
        clock.advance(by: 3600)

        _ = try await recorder.stop()
        let walks = try storedWalks()
        let walk = try #require(walks.first)

        #expect(walk.activeSeconds == 60)
    }
}
