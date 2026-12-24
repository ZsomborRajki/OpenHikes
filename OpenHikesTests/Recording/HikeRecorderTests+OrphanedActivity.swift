//
//  HikeRecorderTests+OrphanedActivity.swift
//  OpenHikesTests
//
//  A launch that ends, or takes up again, a recording it did not start: the app was
//  killed mid-hike, and its Live Activity outlived it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension HikeRecorderTests {
    /// A panel already on the Lock Screen that this process did not put there. It
    /// is not in the stub's calls, so every call there is the recorder's doing.
    private func orphanHarness(
        leftBehind subject: HikeActivityAttributes.Subject?
    ) -> (controller: HikeLiveActivityController, presenter: StubHikeActivityPresenter) {
        let presenter = StubHikeActivityPresenter()
        if let subject { presenter.simulatePreviousLaunch(subject) }
        let defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        return (
            HikeLiveActivityController(
                presenter: presenter,
                defaults: defaults,
                clock: clock.read
            ),
            presenter
        )
    }

    @Test("a launch that finds no session takes down the previous launch's panel")
    func missingSessionEndsTheOrphanedActivity() async {
        let harness = orphanHarness(
            leftBehind: .recording(sessionID: UUID())
        )
        let recorder = makeRecorder(liveActivityController: harness.controller)

        await recorder.recoverOpenSession()
        await harness.controller.settle()

        #expect(recorder.phase == .idle)
        #expect(harness.presenter.endUnownedKinds == [.recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    @Test("a launch that finds no session and no panel does nothing")
    func missingSessionWithNoPanelDoesNothing() async {
        let harness = orphanHarness(leftBehind: nil)
        let recorder = makeRecorder(liveActivityController: harness.controller)

        await recorder.recoverOpenSession()
        await harness.controller.settle()

        #expect(recorder.phase == .idle)
        #expect(harness.presenter.calls.isEmpty)
    }

    /// A followed trail is still a walk the hiker is on, and the tracker adopts
    /// its panel back at the next matched fix.
    @Test("a launch that finds no session leaves a followed trail's panel up")
    func missingSessionLeavesAFollowAlone() async {
        let follow = HikeActivityAttributes.Subject.following(hikeID: UUID())
        let harness = orphanHarness(
            leftBehind: follow
        )
        let recorder = makeRecorder(liveActivityController: harness.controller)

        await recorder.recoverOpenSession()
        await harness.controller.settle()

        #expect(harness.presenter.calls.isEmpty)
        #expect(harness.presenter.shownSubjects == [follow])
    }

    /// Recovering publishes a snapshot, which makes the panel this process's own.
    /// So the discard ends it, and does not sweep it.
    @Test("discarding a recovered recording ends the panel it adopted")
    func discardingARecoveredRecordingEndsTheAdoptedActivity() async throws {
        let recoveredSessionID = UUID()
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: recoveredSessionID, startedAt: clock.now)
        try await journal.append(
            RecordingPoint(
                latitude: 47.63,
                longitude: 12.86,
                timestamp: clock.now,
                horizontalAccuracy: 8
            )
        )
        try await journal.pause(at: clock.now)
        try await journal.close()

        let harness = orphanHarness(
            leftBehind: .recording(sessionID: recoveredSessionID)
        )
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.recoverOpenSession()
        await harness.controller.settle()
        guard case .needsDecision = recorder.recoveryState else {
            Issue.record("the recovered pause should have been offered to the hiker")
            return
        }
        #expect(
            harness.controller.activeSubject == .recording(sessionID: recoveredSessionID),
            "recovering republishes, which is what reclaims the previous launch's panel"
        )

        await recorder.discard()
        await harness.controller.settle()

        #expect(harness.presenter.calls.last == .end(finalState: nil, dismissAfter: nil))
        #expect(harness.presenter.endUnownedKinds.isEmpty)
        #expect(harness.presenter.shownSubjects.isEmpty)
        #expect(try context.fetch(FetchDescriptor<Hike>()).isEmpty)
    }

    @Test("a start that fails before any session takes the orphaned panel down")
    func failingBeforeASessionEndsTheOrphanedActivity() async {
        let harness = orphanHarness(
            leftBehind: .recording(sessionID: UUID())
        )
        let recorder = makeRecorder(liveActivityController: harness.controller)
        source.authorization = .denied

        await recorder.start()
        await harness.controller.settle()

        #expect(recorder.phase == .failed(.locationDenied))
        #expect(harness.presenter.endUnownedKinds == [.recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    /// The start asked for here is an adoption in the real presenter: the
    /// session's id is the one the panel was requested with. A sweep at the top of
    /// `recoverOpenSession` would take that panel down first.
    @Test("resuming a recovered recording reclaims the panel rather than sweeping it")
    func resumingARecoveredRecordingSweepsNothing() async throws {
        let recoveredSessionID = UUID()
        let journal = TrackJournal(directory: directory, clock: clock.read)
        try await journal.start(sessionID: recoveredSessionID, startedAt: clock.now)
        try await journal.append(
            RecordingPoint(
                latitude: 47.63,
                longitude: 12.86,
                timestamp: clock.now,
                horizontalAccuracy: 8
            )
        )
        try await journal.close()

        let harness = orphanHarness(
            leftBehind: .recording(sessionID: recoveredSessionID)
        )
        let recorder = makeRecorder(liveActivityController: harness.controller)
        await recorder.recoverOpenSession()
        await harness.controller.settle()

        #expect(recorder.phase == .recording)
        #expect(harness.presenter.endUnownedKinds.isEmpty)
        #expect(harness.presenter.endCount == 0)
        #expect(
            harness.presenter.startedSubjects == [.recording(sessionID: recoveredSessionID)]
        )
        #expect(
            harness.presenter.shownSubjects == [.recording(sessionID: recoveredSessionID)]
        )
    }
}
