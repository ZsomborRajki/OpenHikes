//
//  WatchRecordPanelsTests.swift
//  OpenHikesSharedTests
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("What the watch's Record screen shows")
struct WatchRecordPanelsTests {
    @Test(
        "while the phone records, what the watch asks or says of its own stands under it, with no way to record",
        arguments: Fixture.awaitingTheHiker
    )
    func watchStandsUnderThePhones(phase: WatchRecordingPhase) {
        let panels = WatchRecordPanels(isPhoneRecording: true, watch: phase)
        #expect(panels.showsPhone)
        #expect(panels.showsWatch)
        #expect(!panels.offersRecording)
    }

    @Test("while the phone records, an idle watch shows nothing of its own", arguments: Fixture.idle)
    func phoneStandsAloneOverAnIdleWatch(phase: WatchRecordingPhase) {
        let panels = WatchRecordPanels(isPhoneRecording: true, watch: phase)
        #expect(panels.showsPhone)
        #expect(!panels.showsWatch)
    }

    @Test("the watch's own recording has the screen to itself", arguments: Fixture.active)
    func watchRecordingStandsAlone(phase: WatchRecordingPhase) {
        let panels = WatchRecordPanels(isPhoneRecording: true, watch: phase)
        #expect(!panels.showsPhone)
        #expect(panels.showsWatch)
    }

    @Test(
        "with no phone recording the watch's panel is all there is",
        arguments: Fixture.awaitingTheHiker + Fixture.idle + Fixture.active
    )
    func watchStandsAloneWithoutThePhone(phase: WatchRecordingPhase) {
        let panels = WatchRecordPanels(isPhoneRecording: false, watch: phase)
        #expect(!panels.showsPhone)
        #expect(panels.showsWatch)
        #expect(panels.offersRecording)
    }

    @Test("Start waits for permission and for a stopped walk to be saved")
    func startWaitsForTheRecorder() {
        #expect(!WatchRecordingPhase.preparing.canStart)
        #expect(!WatchRecordingPhase.saving.canStart)
        #expect(!WatchRecordingPhase.unsaved(Fixture.walk).canStart)
        #expect(WatchRecordingPhase.saved(Fixture.walk).canStart)
        #expect(WatchRecordingPhase.failed("Permission refused").canStart)
    }

    private enum Fixture {
        static let awaitingTheHiker: [WatchRecordingPhase] = [
            .interrupted(recording),
            .interrupted(recording, by: .anotherWorkout, continueRefusal: WatchContinueRefusal("No location")),
            .unreadableJournal, .checkingJournal, .unsaved(walk), .saving, .saved(walk), .failed("Too short"),
        ]
        static let idle: [WatchRecordingPhase] = [.idle, .preparing]
        static let active: [WatchRecordingPhase] = [.recording, .paused]

        private static let start = Date(timeIntervalSince1970: 1_700_000_000)
        private static let recording = WatchRecoveredRecording(
            header: WatchRecordingJournalHeader(sessionID: UUID(), startedAt: start),
            accumulator: WatchWalkAccumulator(),
            wasPaused: false,
            lastRecordedAt: start
        )
        static let walk = WatchRecordedWalk(
            sessionID: UUID(),
            startedAt: start,
            endedAt: start.addingTimeInterval(600),
            distanceMeters: 800,
            activeSeconds: 600,
            fixes: []
        )
    }
}
