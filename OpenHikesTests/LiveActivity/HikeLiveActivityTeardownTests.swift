//
//  HikeLiveActivityTeardownTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

/// Split from ``HikeLiveActivityControllerTests`` for length.
@MainActor
@Suite("Hike Live Activity teardown")
struct HikeLiveActivityTeardownTests {
    @Test("ending the running subject takes it down")
    func endingTheRunningSubject() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.controller.end(
            subject: .recording(sessionID: LiveActivityHarness.sessionID),
            finalState: LiveActivityHarness.recordingRequest(runState: .finished).state,
            dismissAfter: HikeLiveActivityController.finishedDismissAfter
        )
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == nil)
        #expect(
            harness.presenter.calls.last == .end(
                finalState: LiveActivityHarness.recordingRequest(runState: .finished).state,
                dismissAfter: HikeLiveActivityController.finishedDismissAfter
            )
        )
    }

    @Test("ending a subject that is not on screen does nothing")
    func endingAnInactiveSubjectDoesNothing() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.controller.end(subject: .following(hikeID: LiveActivityHarness.hikeID))
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == .recording(sessionID: LiveActivityHarness.sessionID))
        #expect(harness.presenter.endCount == 0)
    }

    @Test("ending everything leaves nothing running")
    func endAllTakesWhateverIsUp() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.controller.endAll()
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == nil)
        #expect(harness.presenter.endCount == 1)
    }

    /// A failed recording's panel goes with the failure, and the Discard after
    /// it asks for the end again.
    @Test("ending twice ends once")
    func endingIsIdempotent() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.controller.endAll()
        harness.controller.endAll()
        await harness.controller.settle()
        #expect(harness.presenter.endCount == 1)
    }

    @Test("a new walk after an end starts immediately")
    func restartingIsNotThrottled() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        harness.controller.endAll()
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(1)
        harness.controller.update(LiveActivityHarness.followingRequest(at: harness.now.date))
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects.count == 2)
        #expect(harness.controller.activeSubject == .following(hikeID: LiveActivityHarness.hikeID))
    }

    // MARK: Staleness

    @Test("the two subjects go stale on different terms")
    func staleDatesDifferBySubject() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(
            harness.presenter.staleIntervals.last
                == HikeLiveActivityController.recordingStaleAfter
        )

        harness.controller.endAll()
        await harness.controller.settle()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()
        #expect(
            harness.presenter.staleIntervals.last
                == HikeLiveActivityController.followingStaleAfter
        )
    }
}
