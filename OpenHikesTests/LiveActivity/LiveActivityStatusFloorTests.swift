//
//  LiveActivityStatusFloorTests.swift
//  OpenHikesTests
//
//  A pause is never refused, because it stops the fixes that would carry a refused
//  update later. A resume and a change of on or off the route each wait ten
//  seconds, each on a clock of its own.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@MainActor
@Suite("Hike Live Activity status floors")
struct LiveActivityStatusFloorTests {
    private func at(_ seconds: TimeInterval) -> Date {
        LiveActivityHarness.start.addingTimeInterval(seconds)
    }

    /// A second recording, to replace the first with no `end` between them: an end
    /// takes the clocks away with the panel, whatever a start does with them.
    private func otherRecording(
        sessionID: UUID,
        runState: HikeActivityAttributes.ContentState.RunState,
        at date: Date
    ) -> HikeActivityRequest {
        HikeActivityRequest(
            attributes: .recording(
                sessionID: sessionID,
                title: "Afternoon walk",
                tintHex: "#34C759",
                startedAt: LiveActivityHarness.start
            ),
            state: .init(
                distanceMeters: 1000,
                runState: runState,
                elapsedSeconds: 600,
                updatedAt: date
            )
        )
    }

    // MARK: A pause is never refused

    @Test("a pause is not refused by a route flip that just happened")
    func pauseSurvivesARecentRouteFlip() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest(offRouteMeters: 4))
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(offRouteMeters: nil, at: at(1))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        harness.now.date = at(3)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, offRouteMeters: nil, at: at(3))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .paused)
    }

    /// The way the app reaches it: a recording's state never carries
    /// `offRouteMeters`, so only another run-state change can come first.
    @Test("a pause is not refused by a resume that just happened")
    func pauseSurvivesARecentResume() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: at(1))
        )
        await harness.controller.settle()

        harness.now.date = at(12)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .running, at: at(12))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .running)

        harness.now.date = at(15)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: at(15))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 3)
        #expect(harness.presenter.updatedStates.last?.runState == .paused)
    }

    // MARK: The clocks are separate

    /// A resume, because a pause bypasses the floor and would pass on a shared
    /// clock too.
    @Test("a route flip does not spend the run-state floor")
    func routeFlipDoesNotSpendTheRunStateFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, offRouteMeters: 4)
        )
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, offRouteMeters: nil, at: at(1))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        harness.now.date = at(3)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .running, offRouteMeters: nil, at: at(3))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .running)
    }

    // MARK: The route floor is still a floor

    @Test("a route flip inside the floor is still refused")
    func routeFlipInsideTheFloorIsRefused() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest(offRouteMeters: 4))
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(offRouteMeters: nil, at: at(1))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        harness.now.date = at(2)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, offRouteMeters: nil, at: at(2))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)

        harness.now.date = at(3)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, offRouteMeters: 3, at: at(3))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)

        // Ten seconds after the flip that spent the floor, not after the run-state
        // change in between.
        harness.now.date = at(11)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, offRouteMeters: 3, at: at(11))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 3)
    }

    // MARK: The rate is still bounded

    /// Only a change from what the panel shows is sent, so pauses and resumes
    /// alternate, and the floor under the resume bounds both. ActivityKit's
    /// ordinary budget is all there is to spend, because the app deliberately
    /// leaves out `NSSupportsLiveActivitiesFrequentUpdates`.
    @Test("hammering pause and resume cannot outrun the floor")
    func hammeringPauseAndResumeIsBounded() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        for second in 1...10 {
            harness.now.date = at(TimeInterval(second))
            harness.controller.update(
                LiveActivityHarness.recordingRequest(
                    runState: second.isMultiple(of: 2) ? .running : .paused,
                    at: at(TimeInterval(second))
                )
            )
            await harness.controller.settle()
        }
        #expect(harness.presenter.updatedStates.count == 1)
        #expect(harness.presenter.updatedStates.last?.runState == .paused)

        harness.now.date = at(11)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .running, at: at(11))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .running)
    }

    @Test("a refused resume is re-offered rather than forgotten")
    func refusedResumeIsRetried() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: at(1))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.last?.runState == .paused)

        harness.now.date = at(2)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .running, at: at(2))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        harness.now.date = at(11)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .running, at: at(11))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .running)
    }

    // MARK: A new walk inherits neither clock

    @Test("a replacing walk does not inherit the run-state floor")
    func replacementClearsTheRunStateFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: at(1))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        let second = UUID()
        harness.now.date = at(2)
        harness.controller.update(
            otherRecording(sessionID: second, runState: .paused, at: at(2))
        )
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects.count == 2)

        harness.now.date = at(3)
        harness.controller.update(
            otherRecording(sessionID: second, runState: .running, at: at(3))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.runState == .running)
    }

    @Test("a replacing walk does not inherit the route floor")
    func replacementClearsTheRouteFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.now.date = at(1)
        harness.controller.update(
            LiveActivityHarness.followingRequest(offRouteMeters: nil, at: at(1))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        harness.now.date = at(2)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(offRouteMeters: nil, at: at(2))
        )
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects.count == 2)

        harness.now.date = at(3)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(offRouteMeters: 3, at: at(3))
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
        #expect(harness.presenter.updatedStates.last?.offRouteMeters == 3)
    }
}
