//
//  LiveActivityHeldResumeTests.swift
//  OpenHikesTests
//
//  A resume inside the flip floor, with no fix after it to offer it again: it
//  is held, and offered when the floor lifts.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@MainActor
@Suite("A resume the flip floor held back")
struct LiveActivityHeldResumeTests {
    private func at(_ seconds: TimeInterval) -> Date {
        LiveActivityHarness.start.addingTimeInterval(seconds)
    }

    /// Recording, then paused at 30 s: the pause lands, and starts the floor.
    private func pausedAtThirty() async -> LiveActivityHarness.Harness {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        harness.now.date = at(30)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .paused, at: at(30)))
        await harness.controller.settle()
        return harness
    }

    @Test("a resume inside the floor lands when the floor lifts, with no fix after it")
    func heldResumeLandsWithoutAFix() async {
        let harness = await pausedAtThirty()
        #expect(harness.presenter.updatedStates.last?.runState == .paused)

        harness.now.date = at(33)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .running, at: at(33)))
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.last?.runState == .paused, "precondition: inside the floor")
        await settleDelegateHop(until: "the held resume to wait out the floor") { harness.waits.isWaiting }
        #expect(harness.waits.requested == [HikeLiveActivityController.minimumFlipInterval - 3])

        harness.now.date = at(40)
        harness.waits.endAll()
        await settleDelegateHop(until: "the held resume to reach the panel") {
            harness.presenter.updatedStates.last?.runState == .running
        }
        await harness.controller.settle()

        #expect(harness.presenter.updatedStates.map(\.runState) == [.paused, .running])
    }

    @Test("a pause after a held resume cancels it")
    func pauseCancelsAHeldResume() async {
        let harness = await pausedAtThirty()
        harness.now.date = at(33)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .running, at: at(33)))
        await settleDelegateHop(until: "the held resume to wait out the floor") { harness.waits.isWaiting }

        harness.now.date = at(41)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .paused, at: at(41)))
        await harness.controller.settle()
        await settleDelegateHop(until: "the held resume's wait to be cancelled") { !harness.waits.isWaiting }

        #expect(harness.presenter.updatedStates.map(\.runState) == [.paused])
    }

    @Test("a walk that ends while a resume is held is not resumed on the panel")
    func endCancelsAHeldResume() async {
        let harness = await pausedAtThirty()
        harness.now.date = at(33)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .running, at: at(33)))
        await settleDelegateHop(until: "the held resume to wait out the floor") { harness.waits.isWaiting }

        harness.controller.end(subject: .recording(sessionID: LiveActivityHarness.sessionID), finalState: nil)
        await harness.controller.settle()
        await settleDelegateHop(until: "the held resume's wait to be cancelled") { !harness.waits.isWaiting }

        #expect(harness.presenter.updatedStates.map(\.runState) == [.paused])
        #expect(harness.presenter.endCount == 1)
    }

    @Test("a walk replaced while its resume is held does not come back")
    func replacementCancelsAHeldResume() async {
        let harness = await pausedAtThirty()
        harness.now.date = at(33)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .running, at: at(33)))
        await settleDelegateHop(until: "the held resume to wait out the floor") { harness.waits.isWaiting }

        let next = UUID()
        harness.now.date = at(34)
        harness.controller.update(LiveActivityHarness.recordingRequest(at: at(34), session: next))
        await settleDelegateHop(until: "the new recording's refresh to be the only wait") {
            harness.waits.delays == [LiveActivityHarness.refreshDelay]
        }
        await harness.controller.settle()

        #expect(harness.controller.activeSubject == .recording(sessionID: next))
        #expect(harness.presenter.startedSubjects.count == 2)
        #expect(harness.presenter.updatedStates.map(\.runState) == [.paused])
    }
}
