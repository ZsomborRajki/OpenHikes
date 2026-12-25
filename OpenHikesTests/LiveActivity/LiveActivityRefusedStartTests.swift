//
//  LiveActivityRefusedStartTests.swift
//  OpenHikesTests
//
//  A start ActivityKit refused, as it refuses one asked for from the
//  background: the controller forgets the panel, and the walk asks again.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@MainActor
@Suite("A Live Activity the system refused to start")
struct LiveActivityRefusedStartTests {
    private let recording = HikeActivityAttributes.Subject.recording(sessionID: LiveActivityHarness.sessionID)

    private func at(_ seconds: TimeInterval) -> Date {
        LiveActivityHarness.start.addingTimeInterval(seconds)
    }

    /// The first start refused, and settled: nothing on screen.
    private func refusedFirstStart() async -> LiveActivityHarness.Harness {
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        return harness
    }

    @Test("a refused start leaves no panel the controller believes in")
    func refusalClearsThePanel() async {
        let harness = await refusedFirstStart()
        #expect(harness.presenter.startedSubjects == [recording])
        #expect(harness.presenter.shownSubjects.isEmpty)
        #expect(harness.controller.activeSubject == nil)
    }

    @Test("the next update for the same walk starts it again")
    func nextUpdateStartsAgain() async {
        let harness = await refusedFirstStart()

        harness.now.date = at(HikeLiveActivityController.minimumUpdateInterval)
        harness.controller.update(LiveActivityHarness.recordingRequest(distanceMeters: 1100, at: harness.now.date))
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [recording, recording])
        #expect(harness.presenter.updatedStates.isEmpty)
        #expect(harness.presenter.shownSubjects == [recording])
        #expect(harness.controller.activeSubject == recording)
        #expect(harness.presenter.startedStates.last?.distanceMeters == 1100)
    }

    @Test("a walk refused moments ago waits out the update interval")
    func retryWaitsOutTheInterval() async {
        let harness = await refusedFirstStart()

        harness.now.date = at(5)
        harness.controller.update(LiveActivityHarness.recordingRequest(distanceMeters: 1010, at: at(5)))
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects == [recording])
        #expect(harness.presenter.calls.count == 1)
    }

    @Test("coming to the front lets the refused walk ask again at once")
    func foregroundLiftsTheWait() async {
        let harness = await refusedFirstStart()

        harness.now.date = at(5)
        harness.postDidBecomeActive()
        harness.controller.update(LiveActivityHarness.recordingRequest(distanceMeters: 1010, at: at(5)))
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [recording, recording])
        #expect(harness.controller.activeSubject == recording)
    }

    @Test("coming to the front asks again for a refused follow with no new update")
    func foregroundReoffersARefusedFollow() async {
        let following = HikeActivityAttributes.Subject.following(hikeID: LiveActivityHarness.hikeID)
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.followingRequest(distanceMeters: 640))
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == nil)

        harness.now.date = at(5)
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [following, following])
        #expect(harness.presenter.startedStates.last?.distanceMeters == 640)
        #expect(harness.controller.activeSubject == following)
    }

    @Test("coming to the front does not bring back a refused walk that has ended")
    func foregroundSkipsAnEndedWalk() async {
        let harness = await refusedFirstStart()

        harness.controller.end(subject: recording)
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [recording])
        #expect(harness.controller.activeSubject == nil)
    }

    @Test("a refused recording is forgotten by the sweep for an unowned panel")
    func foregroundSkipsASweptRecording() async {
        let harness = await refusedFirstStart()

        harness.controller.endUnowned(.recording)
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [recording])
        #expect(harness.controller.activeSubject == nil)
    }

    @Test("a sweep for a recording's panel keeps a refused follow")
    func sweepForARecordingKeepsARefusedFollow() async {
        let following = HikeActivityAttributes.Subject.following(hikeID: LiveActivityHarness.hikeID)
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.controller.endUnowned(.recording)
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [following, following])
        #expect(harness.controller.activeSubject == following)
    }

    @Test("the end of a follow forgets that trail's refusal and no other walk's")
    func forgettingAFollowIsTargeted() async {
        let refusedRecording = await refusedFirstStart()
        refusedRecording.controller.forgetRefusedFollow(hikeID: nil)
        refusedRecording.postDidBecomeActive()
        await refusedRecording.controller.settle()
        #expect(refusedRecording.controller.activeSubject == recording)

        let refusedFollow = LiveActivityHarness.harness()
        refusedFollow.presenter.refusesStarts = 1
        refusedFollow.controller.update(LiveActivityHarness.followingRequest())
        await refusedFollow.controller.settle()
        refusedFollow.controller.forgetRefusedFollow(hikeID: UUID())
        refusedFollow.postDidBecomeActive()
        await refusedFollow.controller.settle()
        #expect(refusedFollow.controller.activeSubject == .following(hikeID: LiveActivityHarness.hikeID))
    }

    @Test("coming to the front does not offer a refused panel that would have gone stale")
    func foregroundSkipsAStaleRefusal() async {
        let harness = await refusedFirstStart()

        harness.now.date = at(HikeLiveActivityController.recordingStaleAfter)
        harness.postDidBecomeActive()
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [recording])
        #expect(harness.controller.activeSubject == nil)
    }

    @Test("another walk is not held back by the refusal")
    func anotherWalkStartsAtOnce() async {
        let harness = await refusedFirstStart()

        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects == [recording, .following(hikeID: LiveActivityHarness.hikeID)])
        #expect(harness.controller.activeSubject == .following(hikeID: LiveActivityHarness.hikeID))
    }

    @Test("a refusal answered after the walk ended changes nothing")
    func refusalAfterAnEndIsIgnored() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.recordingRequest())
        harness.controller.end(subject: recording)
        harness.controller.update(LiveActivityHarness.recordingRequest(session: UUID()))
        await harness.controller.settle()

        #expect(harness.presenter.startedSubjects.count == 2)
        #expect(harness.controller.activeSubject?.isRecording == true)
        #expect(harness.controller.activeSubject != recording)
    }

    @Test("a refusal answered after the walk ended and began again leaves the new panel up")
    func refusalAfterARestartOfTheSameWalkIsIgnored() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.recordingRequest())
        harness.controller.end(subject: recording)
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        #expect(harness.presenter.calls == [
            .start(recording),
            .end(finalState: nil, dismissAfter: nil),
            .start(recording),
        ])
        #expect(harness.controller.activeSubject == recording)
    }

    @Test("a refusal answered after another walk took the panel leaves that walk's up")
    func refusalAfterAReplacementIsIgnored() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.refusesStarts = 1
        harness.controller.update(LiveActivityHarness.followingRequest())
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        #expect(harness.presenter.calls == [
            .start(.following(hikeID: LiveActivityHarness.hikeID)),
            .end(finalState: nil, dismissAfter: nil),
            .start(recording),
        ])
        #expect(harness.controller.activeSubject == recording)
    }
}
