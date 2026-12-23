//
//  LiveActivityControlTests.swift
//  OpenHikesTests
//
//  The refusal the panel draws when its own Pause or Resume could not act.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@MainActor
@Suite("Hike Live Activity controls")
struct LiveActivityControlTests {
    private func at(_ seconds: TimeInterval) -> Date {
        LiveActivityHarness.start.addingTimeInterval(seconds)
    }

    /// A `LiveActivityIntent` has no dialog and no `continueInForeground(_:)`, so a
    /// refusal reaches the panel or it reaches nobody.
    @Test("a refusal reaches the panel")
    func aRefusalIsDrawn() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.last?.controlRefusal == .needsPreciseLocation)
    }

    @Test("a refusal bypasses the ordinary update interval")
    func aRefusalDoesNotWaitForTheUpdateFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        let before = harness.presenter.updatedStates.count

        // Inside the twenty-second update floor.
        harness.now.date = at(11)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.count == before + 1)
    }

    /// Another refusal than the first, because the same one is never sent again.
    @Test("a second refusal inside the flip floor is not sent")
    func refusalsAreFloored() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()
        let after = harness.presenter.updatedStates.count

        // Inside the ten-second flip floor.
        harness.now.date = at(32)
        harness.controller.noteControlRefusal(.failed)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.count == after)
    }

    @Test("the refusal already on the panel is not sent again")
    func aShownRefusalIsNotResent() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()
        let after = harness.presenter.updatedStates.count

        harness.now.date = at(45)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.count == after)
    }

    /// A paused walk takes no fixes, so a refusal that the pause's own floor held
    /// back would never be sent.
    @Test("a refusal just after a pause is sent at once")
    func aRefusalIsNotFlooredByThePause() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        harness.now.date = at(30)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: at(30))
        )
        await harness.controller.settle()

        harness.now.date = at(31)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .paused)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == .needsPreciseLocation)
    }

    @Test("the refusal clears when the pause actually lands")
    func aRefusalClearsOnTheNextRunStateChange() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.last?.controlRefusal != nil)

        harness.now.date = at(30)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: at(60))
        )
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.last?.controlRefusal == nil)
    }

    @Test("an ordinary update carries the refusal rather than dropping it")
    func aRefusalOutlivesOneUpdate() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()

        // Past the twenty-second floor, which the refusal's push restarted: inside
        // it nothing is sent, and that push would be read back here.
        harness.now.date = at(60)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 2000, at: at(60))
        )
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == .needsPreciseLocation)
    }

    @Test("a refusal with no panel up starts nothing")
    func aRefusalWithoutAPanelIsDropped() async {
        let harness = LiveActivityHarness.harness()

        harness.controller.noteControlRefusal(.failed)
        await harness.controller.settle()

        #expect(harness.presenter.calls.isEmpty)
    }

    @Test("a refusal with no panel up is not drawn on the next one")
    func aRefusalWithoutAPanelIsNotCarriedForward() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.noteControlRefusal(.needsPreciseLocation)

        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        // Past the twenty-second floor, and far enough to be worth drawing.
        harness.now.date = at(30)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 2000, at: at(30))
        )
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.count == 1)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == nil)
    }

    @Test("a refusal does not outlive the recording it was drawn on")
    func aRefusalEndsWithItsActivity() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.last?.controlRefusal == .needsPreciseLocation)

        harness.controller.end(
            subject: .recording(sessionID: LiveActivityHarness.sessionID),
            finalState: LiveActivityHarness.recordingRequest(runState: .finished, at: at(30)).state,
            dismissAfter: HikeLiveActivityController.finishedDismissAfter
        )
        let next = UUID()
        harness.now.date = at(60)
        harness.controller.update(LiveActivityHarness.recordingRequest(at: at(60), session: next))
        await harness.controller.settle()

        harness.now.date = at(90)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 2000, at: at(90), session: next)
        )
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects.last == .recording(sessionID: next))
        // The refusal on the first recording, then the second one's update.
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == nil)
    }

    @Test("a refusal does not pass to the walk that replaces its panel")
    func aRefusalIsNotInheritedByAReplacement() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.notRecording)
        await harness.controller.settle()

        harness.now.date = at(31)
        harness.controller.update(LiveActivityHarness.recordingRequest(at: at(31)))
        await harness.controller.settle()

        harness.now.date = at(61)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 2000, at: at(61))
        )
        await harness.controller.settle()

        #expect(harness.controller.activeSubject == .recording(sessionID: LiveActivityHarness.sessionID))
        // The refusal on the follow, then the recording's update.
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.controlRefusal == nil)
    }

    @Test("a refusal on a replacing walk's panel is not floored by the last panel's")
    func aReplacementClearsTheRefusalFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        harness.now.date = at(30)
        harness.controller.noteControlRefusal(.notRecording)

        harness.now.date = at(31)
        harness.controller.update(LiveActivityHarness.recordingRequest(at: at(31)))
        harness.now.date = at(32)
        harness.controller.noteControlRefusal(.needsPreciseLocation)
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.map(\.controlRefusal) == [.notRecording, .needsPreciseLocation])
    }
}
