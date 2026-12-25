//
//  OrphanedActivityTests.swift
//  OpenHikesTests
//
//  Taking down a Live Activity this process did not start. A panel outlives its
//  process, so after the app is killed mid-hike the next launch finds one on the
//  Lock Screen that it holds no handle to, and going stale does not take it down.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing
import UIKit

@Suite("Hike Live Activity orphan takedown")
@MainActor
struct OrphanedActivityTests {
    @Test("a recording left by a previous launch is taken down")
    func orphanedRecordingIsTakenDown() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )
        #expect(
            harness.controller.activeSubject == nil,
            "the point of the scenario is that this process owns nothing"
        )

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    @Test("nothing running is not swept")
    func nothingRunningIsNotSwept() async {
        let harness = LiveActivityHarness.harness()

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.calls.isEmpty)
    }

    /// The tracker adopts a follow's panel back at its next matched fix, so a
    /// recording that turns out not to exist must not take it down.
    @Test("a followed trail survives a recording takedown")
    func followIsNotSweptByARecordingTakedown() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .following(hikeID: LiveActivityHarness.hikeID)
        )

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.calls.isEmpty)
        #expect(
            harness.presenter.shownSubjects == [.following(hikeID: LiveActivityHarness.hikeID)]
        )
    }

    @Test("a followed trail left by a previous launch can be taken down on purpose")
    func orphanedFollowIsTakenDownWhenAsked() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .following(hikeID: LiveActivityHarness.hikeID)
        )

        harness.controller.endUnowned(.following)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.following])
        #expect(harness.presenter.shownSubjects.isEmpty)
    }

    @Test("a followed trail is swept from beside a recording")
    func followIsSweptFromBesideARecording() async {
        let harness = LiveActivityHarness.harness()
        let recording = HikeActivityAttributes.Subject.recording(sessionID: LiveActivityHarness.sessionID)
        harness.presenter.simulatePreviousLaunch(recording)
        harness.presenter.simulatePreviousLaunch(
            .following(hikeID: LiveActivityHarness.hikeID)
        )

        harness.controller.endUnowned(.following)
        await harness.controller.settle()

        #expect(harness.presenter.shownSubjects == [recording])
    }

    @Test("a recording replaces a followed trail left by a previous launch")
    func recordingReplacesAnOrphanedFollow() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .following(hikeID: LiveActivityHarness.hikeID)
        )

        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        #expect(
            harness.presenter.shownSubjects
                == [.recording(sessionID: LiveActivityHarness.sessionID)]
        )
    }

    /// Two can be up from launches of an earlier build. The walk's own is
    /// adopted, so it must not go with the other.
    @Test("a follow takes another's panel down and keeps its own")
    func followReplacesAnotherOrphanedFollow() async {
        let harness = LiveActivityHarness.harness()
        let other = UUID()
        harness.presenter.simulatePreviousLaunch(.following(hikeID: other))
        harness.presenter.simulatePreviousLaunch(
            .following(hikeID: LiveActivityHarness.hikeID)
        )

        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        #expect(
            harness.presenter.calls == [
                .endUnowned(.followingOther(than: LiveActivityHarness.hikeID)),
                .start(.following(hikeID: LiveActivityHarness.hikeID)),
            ]
        )
        #expect(
            harness.presenter.shownSubjects == [.following(hikeID: LiveActivityHarness.hikeID)]
        )
    }

    /// `end(subject:finalState:dismissAfter:)` can leave a finished walk's totals
    /// on screen, and the sweep cannot.
    @Test("a recording this process owns is left to the ordinary end path")
    func ownedRecordingIsNotSwept() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects.count == 1)

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds.isEmpty)
        #expect(
            harness.presenter.shownSubjects
                == [.recording(sessionID: LiveActivityHarness.sessionID)]
        )
    }

    /// The switches say whether the app may put a panel up, and nothing about
    /// taking one down, which is what a hiker who turned the feature off wants.
    @Test("the sweep ignores the hiker's switch")
    func sweepIgnoresTheSwitch() async {
        let harness = LiveActivityHarness.harness(liveActivities: false)
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
    }

    @Test("the sweep ignores the system switch")
    func sweepIgnoresTheSystemSwitch() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.areActivitiesEnabled = false
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
    }

    @Test("sweeping twice takes a panel down once")
    func sweepingTwiceTakesAPanelDownOnce() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.simulatePreviousLaunch(
            .recording(sessionID: LiveActivityHarness.sessionID)
        )

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()
        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(harness.presenter.endUnownedKinds == [.recording])
    }

    @Test("sweeping a recording leaves a follow this process presents alone")
    func sweepDoesNotDisturbAPresentedFollow() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.controller.endUnowned(.recording)
        await harness.controller.settle()

        #expect(
            harness.controller.activeSubject
                == .following(hikeID: LiveActivityHarness.hikeID)
        )
        #expect(harness.presenter.endCount == 0)
        #expect(harness.presenter.endUnownedKinds.isEmpty)
    }

    @Test("a kind matches nothing when there is no subject")
    func kindMatchesNoSubject() {
        let specific = HikeActivityKind.followingHike(LiveActivityHarness.hikeID)
        #expect(!specific.matches(nil))
        #expect(!specific.matches(.following(hikeID: UUID())))
        #expect(specific.matches(.following(hikeID: LiveActivityHarness.hikeID)))
        #expect(HikeActivityKind.recording.matches(nil) == false)
        #expect(HikeActivityKind.following.matches(nil) == false)
        #expect(HikeActivityKind.followingOther(than: LiveActivityHarness.hikeID).matches(nil) == false)
        #expect(
            HikeActivityKind.recording
                .matches(.recording(sessionID: LiveActivityHarness.sessionID))
        )
        #expect(
            HikeActivityKind.following
                .matches(.following(hikeID: LiveActivityHarness.hikeID))
        )
        #expect(
            HikeActivityKind.recording
                .matches(.following(hikeID: LiveActivityHarness.hikeID)) == false
        )
        #expect(
            HikeActivityKind.following
                .matches(.recording(sessionID: LiveActivityHarness.sessionID)) == false
        )
    }
}
