//
//  HikeRecorderTests+PermissionChange.swift
//  OpenHikesTests
//
//  Which phases a change of the location permission is heard in: a recording
//  that is running or paused, however it came to be, and none that is being
//  read back, saved or thrown away. A Resume under way answers it itself.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension HikeRecorderTests {
    private static let firstLatitude = 47.63
    private static let secondLatitude = 47.631

    /// Starts a recording and walks two fixes of it.
    private func startWalk(on hikeRecorder: HikeRecorder) async {
        await hikeRecorder.start()
        source.deliver(fix(latitude: Self.firstLatitude))
        clock.advance(by: 60)
        source.deliver(fix(latitude: Self.secondLatitude))
        await hikeRecorder.journalQueue.drain()
    }

    /// Turns location off, as Settings does, and tells the recorder.
    private func turnLocationOff(for hikeRecorder: HikeRecorder) {
        source.authorization = .denied
        hikeRecorder.locationManagerDidChangeAuthorization(CLLocationManager())
    }

    @Test("a paused recording says location was turned off, after an earlier failure too", arguments: [false, true])
    func pausedRecordingHearsTheChange(afterAFailure: Bool) async {
        let hikeRecorder = makeRecorder()
        await startWalk(on: hikeRecorder)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        if afterAFailure {
            source.authorization = .denied
            await hikeRecorder.resume()
            hikeRecorder.dismissFailure()
            source.authorization = .authorized
        }
        #expect(hikeRecorder.phase == .paused)

        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop(until: "the paused recording to say so") {
            hikeRecorder.phase == .failed(.locationDenied)
        }
    }

    @Test("a recording that goes on after a relaunch stops when location is turned off")
    func recoveredRecordingHearsTheChange() async throws {
        let earlier = makeRecorder()
        await startWalk(on: earlier)
        try await earlier.journal?.close()
        let hikeRecorder = makeRecorder()
        await hikeRecorder.recoverOpenSession()
        #expect(hikeRecorder.recoveryState == .resumed)
        #expect(!earlier.startRequested && !hikeRecorder.startRequested, "no Start is waiting in either")

        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop(until: "the recovered recording to stop") {
            hikeRecorder.phase == .failed(.locationDenied)
        }
        #expect(hikeRecorder.isActive, "the walk is still there to resume or stop")
    }

    /// Core Location reports the permission at every launch, which can land
    /// while the journal is being read. The recovery asks for itself at its
    /// end, and cut short it would show a walk of nothing.
    @Test("a change while a recording is read back leaves the reading to finish", .timeLimit(.minutes(1)))
    func recoveryIsNotCutShort() async throws {
        let earlier = makeRecorder()
        await startWalk(on: earlier)
        try await earlier.journal?.close()
        let gate = HeldJournalOpen()
        defer { gate.letThrough() }
        let reminders = MovementReminderHarness.harness()
        let hikeRecorder = makeRecorder(movementReminders: reminders.controller, openJournalHandle: gate.open)
        let recovering = Task { await hikeRecorder.recoverOpenSession() }
        await settleDelegateHop(until: "the recovery to open the journal") { gate.hasEntered }

        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop()
        #expect(hikeRecorder.phase == .recovering)

        gate.letThrough()
        await recovering.value
        #expect(hikeRecorder.phase == .paused)
        #expect(hikeRecorder.stats.pointCount == 2)
        #expect(source.movementWatchStarts == 0, "with no access there is nothing to watch the pause with")
    }

    @Test("location turned off while a Resume waits on the journal refuses it, and the walk stays paused")
    func waitingResumeAnswersTheChange() async throws {
        let hikeRecorder = makeRecorder()
        await startWalk(on: hikeRecorder)
        hikeRecorder.pause()
        await hikeRecorder.journalQueue.drain()
        let write = TestGate()
        hikeRecorder.journalQueue.enqueue { await write.wait() }
        let resuming = Task { await hikeRecorder.resume() }
        await settleDelegateHop(until: "the Resume to wait on the journal") { hikeRecorder.resumeID != nil }

        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop()
        write.open()
        await resuming.value
        await hikeRecorder.journalQueue.drain()

        #expect(hikeRecorder.phase == .failed(.locationDenied))
        #expect(hikeRecorder.isResumeRefused, "so its Lock Screen panel stays up")
        #expect(source.startCount == 1, "no sensor was started for it")
        let pause = try #require(try await hikeRecorder.journal?.loadSession()?.metadata.pausedIntervals.last)
        #expect(pause.endedAt == nil, "a relaunch finds it paused too")
    }

    /// The app can be suspended, and then ended, once its feed stops.
    @Test("a fix that could not be written is tried again as location is turned off")
    func owedFixIsWritten() async throws {
        let faults = JournalFaults()
        let hikeRecorder = makeRecorder(openJournalHandle: faults.open)
        await startWalk(on: hikeRecorder)
        faults.refuseWrites()
        clock.advance(by: 60)
        source.deliver(fix(latitude: 47.632))
        await hikeRecorder.journalQueue.drain()
        let onDisk = TrackJournal(directory: directory, clock: clock.read)
        #expect(hikeRecorder.stats.pointCount == 3)
        #expect(try await onDisk.loadSession()?.points.count == 2, "precondition: the last is still in memory")

        faults.refuseWrites(nil)
        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop(until: "the recording to stop") { hikeRecorder.phase == .failed(.locationDenied) }
        await hikeRecorder.journalQueue.drain()

        #expect(try await onDisk.loadSession()?.points.count == 3)
    }

    /// Held in the last wait of each, with the phase still what it was.
    @Test(
        "a change while a recording is saved or discarded fails neither",
        .timeLimit(.minutes(1)),
        arguments: [true, false]
    )
    func endingRecordingIsNotFailed(saving: Bool) async throws {
        let sharedStore = BlockingClearRecordingSharedStateStore()
        let hikeRecorder = makeRecorder(sharedStateStore: sharedStore)
        await startWalk(on: hikeRecorder)
        let ending = Task {
            if saving { _ = try await hikeRecorder.stop() } else { await hikeRecorder.discard() }
        }
        await sharedStore.waitForClearToStart()
        let phase = hikeRecorder.phase

        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop()
        #expect(hikeRecorder.phase == phase)

        await sharedStore.releaseClear()
        try await ending.value
        #expect(hikeRecorder.phase == .idle)
    }
}
