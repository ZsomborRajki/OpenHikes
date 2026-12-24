//
//  LiveActivityPreferenceTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing
import UIKit

/// Both switches have to be watched, and not only read at the next `update(_:)`:
/// a panel left by a killed launch has no fixes behind it to bring one, and going
/// stale does not take it down.
@Suite("Hike Live Activity preference reconciliation")
@MainActor
struct LiveActivityPreferenceTests {
    @Test("turning the app's switch off takes down an orphaned recording")
    func switchOffTakesDownAnOrphanedRecording() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )

        harness.defaults.set(false, forKey: SettingsSwitch.liveActivities.key)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    /// Both kinds, where `HikeRecorder.endRecordingActivity(_:)` sweeps recordings
    /// alone and leaves a follow for the tracker to adopt: here the hiker has said
    /// they want neither.
    @Test("turning the app's switch off takes down an orphaned follow")
    func switchOffTakesDownAnOrphanedFollow() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .following(hikeID: LiveActivityHarness.hikeID)
        )

        harness.defaults.set(false, forKey: SettingsSwitch.liveActivities.key)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.following])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    @Test("turning the switch off with nothing running takes nothing down")
    func switchOffWithNothingRunningTakesNothingDown() async {
        let harness = LiveActivityHarness.harness()

        harness.defaults.set(false, forKey: SettingsSwitch.liveActivities.key)
        await harness.controller.settle()

        #expect(harness.presenter.calls.isEmpty)
    }

    @Test("turning the switch off ends a presented walk with no further fix")
    func switchOffEndsAPresentedWalkWithoutAnotherFix() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(harness.controller.activeSubject != nil)

        harness.defaults.set(false, forKey: SettingsSwitch.liveActivities.key)
        await harness.controller.settle()

        #expect(harness.presenter.endCount == 1)
        #expect(harness.controller.activeSubject == nil)
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    /// `UserDefaults.didChangeNotification` fires for every key in the suite, and
    /// for a rewrite of the same value.
    @Test("an unrelated defaults write leaves a running walk alone")
    func unrelatedDefaultsWriteLeavesTheWalkAlone() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.defaults.set("metric", forKey: "settings.unitsForThisTestOnly")
        await harness.controller.settle()

        #expect(harness.presenter.endCount == 0)
        #expect(
            harness.controller.activeSubject
                == .recording(sessionID: LiveActivityHarness.sessionID)
        )
    }

    @Test("the system's switch going off takes down an orphan on return")
    func systemSwitchOffTakesDownAnOrphan() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )
        harness.presenter.areActivitiesEnabled = false

        harness.controller.reconcileWithPreferences()
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    /// The registration itself, which every other test here passes without: the
    /// one above calls `reconcileWithPreferences()` directly.
    @Test("the app becoming active is what re-asks the system's switch")
    func theAppBecomingActiveTakesDownAnOrphan() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )
        harness.presenter.areActivitiesEnabled = false

        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    /// Two assertions, because they fail for different reasons: a handler that
    /// captured the controller strongly would keep it alive, and a token that
    /// outlived it would go on reconciling.
    @Test("a released controller is not kept alive by its own observer")
    func aReleasedControllerObservesNothing() {
        let presenter = StubHikeActivityPresenter()
        let center = NotificationCenter()
        weak var released: HikeLiveActivityController?

        do {
            let controller = HikeLiveActivityController(
                presenter: presenter,
                defaults: LiveActivityHarness.defaults(),
                lifecycleCenter: center
            )
            released = controller
            withExtendedLifetime(controller) { /* released at the end of this scope */ }
        }

        #expect(released == nil, "the notification centre must not own the controller")

        presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )
        presenter.areActivitiesEnabled = false
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        #expect(presenter.endUnownedKinds.isEmpty)
        #expect(!presenter.shownSubjects.isEmpty, "nothing is left to take the orphan down")
    }

    /// An orphaned recording is what a resumed walk is about to adopt.
    @Test("reconciling while enabled leaves an orphan for the walk to adopt")
    func reconcilingWhileEnabledLeavesTheOrphan() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )

        harness.controller.reconcileWithPreferences()
        await harness.controller.settle()

        #expect(harness.presenter.calls.isEmpty)
        #expect(
            harness.presenter.shownSubjects
                == [.recording(sessionID: LiveActivityHarness.sessionID)]
        )
    }
}
