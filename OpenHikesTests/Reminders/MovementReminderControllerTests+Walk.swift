//
//  MovementReminderControllerTests+Walk.swift
//  OpenHikesTests
//
//  What ``MovementReminderController`` makes of a paused walk's fixes. They
//  come from feeds the walk does not own, so they arrive out of order, and
//  some were taken before the Pause.
//

import Foundation
@testable import OpenHikes
import Testing

extension MovementReminderControllerTests {
    @Test("covering the trail with the walk paused posts the walk reminder")
    func walkingWhilePausedPostsTheReminder() async {
        let harness = MovementReminderHarness.harness()
        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 1200, on: start)

        harness.controller.walkObserved(distanceAlongRoute: 1400, at: start)
        harness.controller.walkObserved(
            distanceAlongRoute: 1900,
            at: start.addingTimeInterval(1800)
        )
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.resumeWalk])
        #expect(harness.notifier.posted.first?.body.contains("Ridge Loop") == true)
    }

    /// No walk starts beside a recording, but a launch can bring back a paused
    /// one beside a recording it recovers.
    @Test("a recording suppresses the walk's reminder")
    func recordingOutranksTheWalk() async {
        let harness = MovementReminderHarness.harness()
        harness.controller.hasActiveRecording = { true }
        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 0, on: start)

        harness.controller.walkObserved(distanceAlongRoute: 2000, at: start)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    /// A hiker who turned round at the summit is covering ground too.
    @Test("the walk's displacement is measured in both directions")
    func walkingBackDownAlsoReminds() async {
        let harness = MovementReminderHarness.harness()
        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 2000, on: start)

        harness.controller.walkObserved(distanceAlongRoute: 1400, at: start)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.resumeWalk])
    }

    @Test("resuming or ending the walk withdraws its reminder")
    func walkResumeWithdraws() async {
        let harness = MovementReminderHarness.harness()
        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 0, on: start)

        harness.controller.walkDidResumeOrEnd()
        harness.controller.walkObserved(distanceAlongRoute: 3000, at: start)
        await harness.controller.settle()

        #expect(harness.notifier.withdrawn.contains(.resumeWalk))
        #expect(harness.notifier.posted.isEmpty)
    }

    /// A fresh watch has no earlier reading to reject this one against, so
    /// only the time of the pause can.
    @Test("a fix taken before the walk was paused is not evidence about the pause")
    func prePauseWalkFixIsDropped() async {
        let harness = MovementReminderHarness.harness()
        harness.controller.walkDidPause(
            trailTitle: "Ridge Loop",
            atDistance: 1200,
            on: start.addingTimeInterval(600)
        )

        // A kilometre away, and taken while the hiker was still walking it.
        harness.controller.walkObserved(distanceAlongRoute: 200, at: start)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    /// The background feed matches behind an await, so an older reading can
    /// come last.
    @Test("a walk reading older than one already taken is dropped")
    func outOfOrderWalkFixIsDropped() async {
        let harness = MovementReminderHarness.harness()
        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 1200, on: start)

        harness.controller.walkObserved(
            distanceAlongRoute: 1250,
            at: start.addingTimeInterval(600)
        )
        harness.controller.walkObserved(
            distanceAlongRoute: 2000,
            at: start.addingTimeInterval(300)
        )
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    @Test("movement after the pause still reminds")
    func postPauseWalkFixStillReminds() async {
        let harness = MovementReminderHarness.harness()
        let pausedAt = start.addingTimeInterval(600)
        harness.controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 1200, on: pausedAt)

        harness.controller.walkObserved(distanceAlongRoute: 200, at: start)
        harness.controller.walkObserved(
            distanceAlongRoute: 2000,
            at: pausedAt.addingTimeInterval(300)
        )
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.resumeWalk])
    }
}
