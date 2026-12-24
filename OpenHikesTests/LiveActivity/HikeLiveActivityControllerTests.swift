//
//  HikeLiveActivityControllerTests.swift
//  OpenHikesTests
//
//  What the app decides about the Lock Screen, above the ``HikeActivityPresenting``
//  seam. Under `xcodebuild test` `ActivityAuthorizationInfo` reports activities
//  disabled and `Activity.request` throws, so a suite that talked to ActivityKit
//  could only assert that nothing happened.
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

/// Records what the controller asked of ActivityKit.
///
/// ``shownSubjects`` is what the *system* shows, not a memory of the calls made,
/// so ``simulatePreviousLaunch(_:)`` leaves the app where a relaunch does: with
/// a panel on screen that nothing in this process holds a handle to.
@MainActor
final class StubHikeActivityPresenter: HikeActivityPresenting {
    enum Call: Equatable {
        case start(HikeActivityAttributes.Subject)
        case update(HikeActivityAttributes.ContentState)
        case end(finalState: HikeActivityAttributes.ContentState?, dismissAfter: TimeInterval?)
        /// A sweep that took something down. One that found nothing changed
        /// nothing, and is not recorded.
        case endUnowned(HikeActivityKind)
    }

    var areActivitiesEnabled = true
    private(set) var calls: [Call] = []
    private(set) var staleIntervals: [TimeInterval] = []
    /// Every live panel, this process's and those an earlier one left. A walk's
    /// closing figures are not live, and are not here.
    private(set) var shownSubjects: [HikeActivityAttributes.Subject] = []
    /// The panel this process has a handle to.
    private var held: HikeActivityAttributes.Subject?

    /// Puts up a panel that this process never started. Not in ``calls``, because
    /// nothing here did it.
    func simulatePreviousLaunch(_ subject: HikeActivityAttributes.Subject) {
        shownSubjects.append(subject)
    }

    var startedSubjects: [HikeActivityAttributes.Subject] {
        calls.compactMap { call in
            if case .start(let subject) = call { return subject }
            return nil
        }
    }

    var updatedStates: [HikeActivityAttributes.ContentState] {
        calls.compactMap { call in
            if case .update(let state) = call { return state }
            return nil
        }
    }

    private(set) var startedStates: [HikeActivityAttributes.ContentState] = []

    var endCount: Int {
        calls.count { call in
            if case .end = call { return true }
            return false
        }
    }

    var endUnownedKinds: [HikeActivityKind] {
        calls.compactMap { call in
            if case .endUnowned(let kind) = call { return kind }
            return nil
        }
    }

    /// How many of the next starts the system refuses, as ActivityKit does a
    /// request made from the background. A refused start is still in ``calls``, and
    /// puts nothing on screen.
    var refusesStarts = 0

    func start(
        _ attributes: HikeActivityAttributes,
        state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval
    ) -> Bool {
        staleIntervals.append(staleAfter)
        startedStates.append(state)
        calls.append(.start(attributes.subject))
        guard refusesStarts == 0 else {
            refusesStarts -= 1
            return false
        }
        held = attributes.subject
        // One already up for the same walk is adopted.
        if !shownSubjects.contains(attributes.subject) { shownSubjects.append(attributes.subject) }
        return true
    }

    func update(
        _ state: HikeActivityAttributes.ContentState,
        staleAfter: TimeInterval
    ) {
        staleIntervals.append(staleAfter)
        calls.append(.update(state))
    }

    func end(
        finalState: HikeActivityAttributes.ContentState?,
        dismissAfter: TimeInterval?
    ) {
        shownSubjects.removeAll { $0 == held }
        held = nil
        calls.append(.end(finalState: finalState, dismissAfter: dismissAfter))
    }

    func endUnowned(_ kind: HikeActivityKind) {
        guard shownSubjects.contains(where: kind.matches) else { return }
        shownSubjects.removeAll(where: kind.matches)
        if kind.matches(held) { held = nil }
        calls.append(.endUnowned(kind))
    }
}

@MainActor
@Suite("Hike Live Activity controller")
struct HikeLiveActivityControllerTests {
    // MARK: Starting

    @Test("the first update starts an activity")
    func firstUpdateStarts() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(harness.presenter.startedSubjects == [.recording(sessionID: LiveActivityHarness.sessionID)])
        #expect(harness.controller.activeSubject == .recording(sessionID: LiveActivityHarness.sessionID))
    }

    @Test("the app's switch is respected")
    func disabledPreferenceStartsNothing() async {
        let harness = LiveActivityHarness.harness(liveActivities: false)
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(harness.presenter.calls.isEmpty)
        #expect(!harness.controller.isEnabled)
    }

    @Test("the system's switch is respected")
    func systemDisabledStartsNothing() async {
        let harness = LiveActivityHarness.harness()
        harness.presenter.areActivitiesEnabled = false
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(harness.presenter.calls.isEmpty)
    }

    @Test("turning the switch off mid-walk takes the activity down")
    func disablingMidWalkEndsTheActivity() async {
        let presenter = StubHikeActivityPresenter()
        let defaults = LiveActivityHarness.defaults()
        let controller = HikeLiveActivityController(
            presenter: presenter,
            defaults: defaults,
            clock: { LiveActivityHarness.start }
        )
        controller.update(LiveActivityHarness.recordingRequest())
        await controller.settle()
        #expect(!presenter.shownSubjects.isEmpty)

        defaults.set(false, forKey: SettingsSwitch.liveActivities.key)
        controller.update(LiveActivityHarness.recordingRequest(distanceMeters: 2000))
        await controller.settle()
        #expect(presenter.endCount == 1)
        #expect(controller.activeSubject == nil)
    }

    // MARK: Precedence

    /// A hiker can record along the trail they follow, and the recording is the
    /// one that would be lost.
    @Test("a recording takes the screen from a followed trail")
    func recordingOutranksFollowing() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == .following(hikeID: LiveActivityHarness.hikeID))

        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == .recording(sessionID: LiveActivityHarness.sessionID))
        #expect(harness.presenter.startedSubjects.last == .recording(sessionID: LiveActivityHarness.sessionID))
    }

    /// Two activities of one attributes type can be on the Lock Screen at once, so
    /// the follow has to be gone before the recording arrives.
    @Test("the followed trail is ended before the recording starts")
    func replacementEndsBeforeItStarts() async throws {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        let endIndex = try #require(
            harness.presenter.calls.firstIndex { call in
                if case .end = call { return true }
                return false
            }
        )
        let recordingStart = try #require(
            harness.presenter.calls.firstIndex(
                of: .start(.recording(sessionID: LiveActivityHarness.sessionID))
            )
        )
        #expect(endIndex < recordingStart)
    }

    @Test("a followed trail never takes the screen from a recording")
    func followingDoesNotOutrankRecording() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()
        #expect(harness.controller.activeSubject == .recording(sessionID: LiveActivityHarness.sessionID))
        #expect(harness.presenter.startedSubjects.count == 1)
    }

    // MARK: Throttling

    @Test("a second update inside the interval is dropped")
    func updatesAreThrottled() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(5)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 5000, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.isEmpty)
    }

    @Test("an update past the interval and the distance threshold lands")
    func updatesPastTheIntervalLand() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(
            HikeLiveActivityController.minimumUpdateInterval
        )
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 1100, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)
    }

    @Test("time alone does not buy an update")
    func standingStillIsNotWorthAnUpdate() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(600)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(distanceMeters: 1001, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.isEmpty)
    }

    @Test("pausing bypasses the throttle")
    func pausingBypassesTheThrottle() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.recordingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(1)
        harness.controller.update(
            LiveActivityHarness.recordingRequest(runState: .paused, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.last?.isPaused == true)
    }

    @Test("losing the trail bypasses the throttle")
    func leavingTheTrailBypassesTheThrottle() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(1)
        harness.controller.update(
            LiveActivityHarness.followingRequest(offRouteMeters: nil, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)
        #expect(harness.presenter.updatedStates.last?.offRouteMeters == nil)
    }

    @Test("a second status flip inside the floor waits")
    func flipBypassHasAFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(1)
        harness.controller.update(
            LiveActivityHarness.followingRequest(offRouteMeters: nil, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(2)
        harness.controller.update(
            LiveActivityHarness.followingRequest(offRouteMeters: 3, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 1)
    }

    @Test("a status flip past the floor lands")
    func flipBypassResumesPastTheFloor() async {
        let harness = LiveActivityHarness.harness()
        harness.controller.update(LiveActivityHarness.followingRequest())
        await harness.controller.settle()

        harness.now.date = LiveActivityHarness.start.addingTimeInterval(1)
        harness.controller.update(
            LiveActivityHarness.followingRequest(offRouteMeters: nil, at: harness.now.date)
        )
        await harness.controller.settle()

        harness.now.date = harness.now.date.addingTimeInterval(
            HikeLiveActivityController.minimumFlipInterval
        )
        harness.controller.update(
            LiveActivityHarness.followingRequest(offRouteMeters: 3, at: harness.now.date)
        )
        await harness.controller.settle()
        #expect(harness.presenter.updatedStates.count == 2)
    }
}
