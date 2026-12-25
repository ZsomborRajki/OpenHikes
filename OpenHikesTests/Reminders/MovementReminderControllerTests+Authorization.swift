//
//  MovementReminderControllerTests+Authorization.swift
//  OpenHikesTests
//
//  What the controller gives back when iOS will not show a reminder: the
//  location feed, with its background activity session and its indicator, that
//  the recorder holds open for one.
//
//  The answer comes in the hiker's own time. A refusal applied after Resume,
//  or to a later pause, would park the sensors of a running recording, which
//  is what the held prompts here are for.
//

import Foundation
@testable import OpenHikes
import Testing
import UIKit

extension MovementReminderControllerTests {
    @Test("a refused permission gives the recording's watch back")
    func refusedPermissionEndsTheWatch() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.isAuthorized = false
        var endedWatches = 0
        harness.controller.watchingDidEnd = { endedWatches += 1 }

        #expect(harness.controller.recordingDidPause(at: MovementReminderHarness.anchor, on: start))
        await harness.controller.settle()

        #expect(endedWatches == 1, "the recorder is the only thing that can stop the feed")
        #expect(
            !harness.controller.isWatchingPausedRecording,
            "and the anchor goes with it, so a fix that arrives anyway measures nothing"
        )
    }

    @Test("a refusal that lands after Resume ends no watch")
    func lateRefusalAfterResumeEndsNoWatch() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.holdsThePrompt = true
        var endedWatches = 0
        harness.controller.watchingDidEnd = { endedWatches += 1 }
        harness.controller.recordingDidPause(at: MovementReminderHarness.anchor, on: start)
        guard await harness.notifier.awaitPrompt() else { return }
        harness.controller.recordingDidResume()

        harness.notifier.answerPrompt(allowing: false)
        await harness.controller.settle()

        #expect(endedWatches == 0)
    }

    @Test("a refusal does not take the next pause's watch")
    func lateRefusalLeavesALaterPauseWatched() async {
        let harness = MovementReminderHarness.harness()
        harness.notifier.holdsThePrompt = true
        var endedWatches = 0
        harness.controller.watchingDidEnd = { endedWatches += 1 }
        harness.controller.recordingDidPause(at: MovementReminderHarness.anchor, on: start)
        guard await harness.notifier.awaitPrompt() else { return }
        harness.controller.recordingDidResume()
        harness.controller.recordingDidPause(
            at: MovementReminderHarness.anchor,
            on: start.addingTimeInterval(1800)
        )

        harness.notifier.answerPrompt(allowing: false)
        await harness.controller.settle()

        #expect(endedWatches == 0)
        #expect(harness.controller.isWatchingPausedRecording)
    }

    /// Through the reconcile call alone:
    /// ``theAppBecomingActiveRechecksPermission()`` holds the registration
    /// that reaches it.
    @Test("permission revoked during a pause stops the watch on the way back")
    func revokedPermissionEndsTheWatchOnReturn() async {
        let harness = MovementReminderHarness.harness()
        var endedWatches = 0
        harness.controller.watchingDidEnd = { endedWatches += 1 }
        harness.controller.recordingDidPause(at: MovementReminderHarness.anchor, on: start)
        await harness.controller.settle()
        #expect(endedWatches == 0, "precondition: the pause was allowed its watch")

        harness.notifier.isAuthorized = false
        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()

        #expect(endedWatches == 1)
        #expect(
            harness.notifier.authorizationRequests == 1,
            "coming back to the app is not a moment to ask the hiker anything"
        )
        #expect(harness.notifier.silentChecks == 1)
    }

    /// The registration the case above skips. The wrong message, a dropped
    /// token or an untyped post that no longer bridges would leave every other
    /// test here green.
    @Test("the app becoming active is what re-checks the permission")
    func theAppBecomingActiveRechecksPermission() async {
        let harness = MovementReminderHarness.harness()
        var endedWatches = 0
        harness.controller.watchingDidEnd = { endedWatches += 1 }
        harness.controller.recordingDidPause(at: MovementReminderHarness.anchor, on: start)
        await harness.controller.settle()
        #expect(endedWatches == 0, "precondition: the pause was allowed its watch")

        harness.notifier.isAuthorized = false
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(endedWatches == 1)
        #expect(!harness.controller.isWatchingPausedRecording)
        #expect(
            harness.notifier.authorizationRequests == 1,
            "coming back to the app is not a moment to ask the hiker anything"
        )
    }

    /// Two assertions, because they fail for different reasons: a strong
    /// capture in the handler keeps the controller alive, and an observation
    /// that outlives it goes on asking. `LifecycleObservationTokenTests` holds
    /// the second against Foundation.
    @Test("a released controller is not kept alive by its own observer")
    func aReleasedControllerObservesNothing() {
        let notifier = StubMovementReminderNotifier()
        let center = NotificationCenter()
        let suite = Scratch.defaults()
        suite.set(true, forKey: SettingsSwitch.movementReminders.key)
        weak var released: MovementReminderController?

        do {
            let controller = MovementReminderController(
                notifier: notifier,
                defaults: suite,
                lifecycleCenter: center
            )
            released = controller
            withExtendedLifetime(controller) { /* released at the end of this scope */ }
        }

        #expect(released == nil, "the notification centre must not own the controller")

        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        #expect(notifier.silentChecks == 0)
        #expect(notifier.authorizationRequests == 0)
    }

    /// Every app activation runs this, so it must not make a cross-process
    /// call each time.
    @Test("returning to the foreground with nothing watched asks nothing")
    func foregroundWithNothingWatchedAsksNothing() async {
        let harness = MovementReminderHarness.harness()

        harness.controller.reconcileWithAuthorization(prompting: false)
        await harness.controller.settle()

        #expect(harness.notifier.silentChecks == 0)
        #expect(harness.notifier.authorizationRequests == 0)
    }
}
