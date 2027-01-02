//
//  LiveActivityRefreshTests.swift
//  OpenHikesTests
//
//  A hiker who rests while recording gives the panel nothing new to show. It is
//  sent again before the system calls it stale, and only while it has to be.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import RealModule
import Testing

@MainActor
@Suite("A recording's panel during a rest")
struct LiveActivityRefreshTests {
    private static let delay = LiveActivityHarness.refreshDelay

    private func at(_ seconds: TimeInterval) -> Date {
        LiveActivityHarness.start.addingTimeInterval(seconds)
    }

    private func recording() async -> LiveActivityHarness.Harness {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        await waitForRefresh(in: harness)
        return harness
    }

    private func waitForRefresh(
        in harness: LiveActivityHarness.Harness,
        after delay: TimeInterval = Self.delay
    ) async {
        await settleDelegateHop(until: "a refresh to wait for its moment") { harness.waits.delays == [delay] }
    }

    private func waitForNoRefresh(in harness: LiveActivityHarness.Harness) async {
        await settleDelegateHop(until: "the refresh to be cancelled") { !harness.waits.isWaiting }
    }

    @Test("a running recording with nothing new is sent again before it is stale, for as long as the rest lasts")
    func restIsSentAgain() async throws {
        let harness = await recording()
        for rest in 1...3 {
            let now = at(Self.delay * Double(rest))
            harness.now.date = now
            harness.waits.endAll()
            await settleDelegateHop(until: "refresh \(rest)") { harness.presenter.updatedStates.count == rest }
            await waitForRefresh(in: harness)

            let sent = try #require(harness.presenter.updatedStates.last)
            #expect(sent.updatedAt == now)
            let jump = sent.timerStart.timeIntervalSince(LiveActivityHarness.recordingRequest().state.timerStart)
            #expect(jump.isApproximatelyEqual(to: 0, absoluteTolerance: 0.001), "the clock jumped")
            var figures = sent
            figures.updatedAt = LiveActivityHarness.start
            figures.elapsedSeconds = LiveActivityHarness.recordingRequest().state.elapsedSeconds
            #expect(figures == LiveActivityHarness.recordingRequest().state)
        }
        #expect(Self.delay < HikeLiveActivityController.recordingStaleAfter)
    }

    /// The recorder counts from a clock that a correction does not move.
    @Test("a wall clock that is set during a rest does not move the recording's", arguments: [3600, -3600])
    func clockChangeKeepsTheElapsedTime(correction: TimeInterval) async throws {
        let harness = await recording()
        harness.now.correction = correction
        harness.now.date = at(Self.delay + correction)
        harness.waits.endAll()
        await settleDelegateHop(until: "the refresh") { !harness.presenter.updatedStates.isEmpty }

        let sent = try #require(harness.presenter.updatedStates.last)
        let elapsed = LiveActivityHarness.recordingRequest().state.elapsedSeconds + Self.delay
        #expect(sent.elapsedSeconds.isApproximatelyEqual(to: elapsed, absoluteTolerance: 0.001))
        #expect(sent.updatedAt == at(Self.delay + correction))
    }

    @Test("an update that lands puts the refresh off")
    func updatePutsTheRefreshOff() async {
        let harness = await recording()
        harness.now.date = at(300)
        harness.controller.update(LiveActivityHarness.recordingRequest(distanceMeters: 1100, at: at(300)))
        await harness.controller.settle()
        await settleDelegateHop(until: "the refresh to be set again") { harness.waits.requested.count == 2 }
        await waitForRefresh(in: harness)
        #expect(harness.presenter.updatedStates.count == 1)
    }

    /// A refusal goes out with the figures as they were, and the system counts
    /// their age from `updatedAt`.
    @Test("a refused button does not put the refresh off")
    func refusalKeepsTheMoment() async {
        let harness = await recording()
        harness.now.date = at(300)
        harness.controller.noteControlRefusal(.failed)
        await harness.controller.settle()
        await waitForRefresh(in: harness, after: Self.delay - 300)
    }

    @Test("a paused recording is not sent again, and a resumed one is")
    func pauseStopsTheRefresh() async {
        let harness = await recording()
        harness.now.date = at(60)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .paused, at: at(60)))
        await harness.controller.settle()
        await waitForNoRefresh(in: harness)

        harness.now.date = at(1800)
        harness.controller.update(LiveActivityHarness.recordingRequest(runState: .running, at: at(1800)))
        await harness.controller.settle()
        await waitForRefresh(in: harness)
        #expect(harness.presenter.updatedStates.map(\.runState) == [.paused, .running])
    }

    @Test("a recording that ends, or is switched off, is not sent again", arguments: [true, false])
    func endStopsTheRefresh(bySwitch: Bool) async {
        let harness = await recording()
        if bySwitch {
            harness.defaults.set(false, forKey: SettingsSwitch.liveActivities.key)
            harness.controller.reconcileWithPreferences()
        } else {
            harness.controller.end(subject: .recording(sessionID: LiveActivityHarness.sessionID))
        }
        await harness.controller.settle()
        await waitForNoRefresh(in: harness)
        #expect(harness.presenter.updatedStates.isEmpty)
    }

    @Test("a start the system refused is not sent again")
    func refusedStartStopsTheRefresh() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        await waitForNoRefresh(in: harness)
        #expect(harness.controller.activeSubject == nil)
        #expect(harness.presenter.updatedStates.isEmpty)
    }

    /// Nothing keeps the app running for a follow in the background.
    @Test("a followed trail is not sent again")
    func followIsNotSentAgain() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()
        // A recording's wait, asked for after it, is the first there is.
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        await waitForRefresh(in: harness)
        #expect(harness.waits.requested == [Self.delay])
    }
}
