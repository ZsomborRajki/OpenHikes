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
        "while the phone records, a walk that has ended stands under it, with no way to record",
        arguments: Fixture.ended
    )
    func endedWalkStandsUnderThePhones(phase: WatchRecordingPhase) {
        let panels = WatchRecordPanels(isPhoneRecording: true, watch: phase)
        #expect(panels.showsPhone)
        #expect(panels.showsWatch)
        #expect(!panels.offersRecording)
    }

    @Test("while the phone records, a watch with no walk shows nothing of its own", arguments: Fixture.withoutWalk)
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
        arguments: Fixture.ended + Fixture.withoutWalk + Fixture.active
    )
    func watchStandsAloneWithoutThePhone(phase: WatchRecordingPhase) {
        let panels = WatchRecordPanels(isPhoneRecording: false, watch: phase)
        #expect(!panels.showsPhone)
        #expect(panels.showsWatch)
        #expect(panels.offersRecording)
    }

    private enum Fixture {
        static let ended: [WatchRecordingPhase] = [
            .interrupted(recording),
            .interrupted(recording, by: .anotherWorkout, continueRefusal: WatchContinueRefusal("No location")),
            .unreadableJournal, .checkingJournal, .unsaved(walk), .saving, .saved(walk),
        ]
        static let withoutWalk: [WatchRecordingPhase] = [.idle, .preparing, .failed("No location")]
        static let active: [WatchRecordingPhase] = [.recording, .paused]

        private static let start = Date(timeIntervalSince1970: 1_700_000_000)
        private static let recording = WatchRecoveredRecording(
            header: WatchRecordingJournalHeader(sessionID: UUID(), startedAt: start),
            accumulator: WatchWalkAccumulator(),
            wasPaused: false,
            lastRecordedAt: start
        )
        private static let walk = WatchRecordedWalk(
            sessionID: UUID(),
            startedAt: start,
            endedAt: start.addingTimeInterval(600),
            distanceMeters: 800,
            activeSeconds: 600,
            fixes: []
        )
    }
}
