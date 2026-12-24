//
//  HikeRecorderTests+PermissionChange.swift
//  OpenHikesTests
//
//  Which phases a change of the location permission is heard in: a recording
//  that is running or paused, however it came to be, and none that is being
//  read back, saved or thrown away.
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
        #expect(!hikeRecorder.isAwaitingStartAnswer)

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
        let hikeRecorder = makeRecorder(openJournalHandle: gate.open)
        let recovering = Task { await hikeRecorder.recoverOpenSession() }
        await settleDelegateHop(until: "the recovery to open the journal") { gate.hasEntered }

        turnLocationOff(for: hikeRecorder)
        await settleDelegateHop()
        #expect(hikeRecorder.phase == .recovering)

        gate.letThrough()
        await recovering.value
        #expect(hikeRecorder.phase == .paused)
        #expect(hikeRecorder.stats.pointCount == 2)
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
