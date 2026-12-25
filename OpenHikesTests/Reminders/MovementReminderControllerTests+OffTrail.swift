//
//  MovementReminderControllerTests+OffTrail.swift
//  OpenHikesTests
//
//  When the hiker is told of having left the trail, given the distances.
//  ``MovementReminderPolicy/offTrailMeters`` and ``OffTrailWatch`` argue the
//  rules.
//

import Foundation
@testable import OpenHikes
import Testing

extension MovementReminderControllerTests {
    static let trail = "Ridge Loop"
    /// Comfortably past ``MovementReminderPolicy/offTrailMeters``.
    static let wellOff = 400.0
    /// Inside ``MovementReminderPolicy/onTrailAgainMeters``.
    static let onTheLine = 20.0
    static let dwell = MovementReminderPolicy.offTrailDwell

    func observe(
        _ harness: MovementReminderHarness.Harness,
        offRouteMeters: Double?,
        after seconds: TimeInterval
    ) {
        harness.controller.walkObserved(
            offRouteMeters: offRouteMeters,
            trailTitle: Self.trail,
            at: start.addingTimeInterval(seconds)
        )
    }

    // MARK: Saying it

    @Test("walking off the trail and staying off posts the reminder")
    func leavingTheTrailPostsTheReminder() async {
        let harness = MovementReminderHarness.harness()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.leftTheTrail])
        #expect(harness.notifier.posted.first?.body.contains(Self.trail) == true)
    }

    @Test("one fix off the line says nothing")
    func aSingleFixSaysNothing() async {
        let harness = MovementReminderHarness.harness()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    @Test("a hiker inside the off-trail threshold is not told")
    func staysQuietInsideTheThreshold() async {
        let harness = MovementReminderHarness.harness()
        let justInside = MovementReminderPolicy.offTrailMeters - 1

        observe(harness, offRouteMeters: justInside, after: 0)
        observe(harness, offRouteMeters: justInside, after: Self.dwell * 3)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    // MARK: Saying it once

    @Test("one departure is reported once, however long it lasts")
    func reportsADepartureOnce() async {
        let harness = MovementReminderHarness.harness()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        for elapsed in stride(from: Self.dwell, through: Self.dwell * 20, by: Self.dwell) {
            observe(harness, offRouteMeters: Self.wellOff, after: elapsed)
        }
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.leftTheTrail])
    }

    @Test("rejoining the trail re-arms the reminder")
    func rejoiningReArmsTheReminder() async {
        let harness = MovementReminderHarness.harness()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell)
        await harness.controller.settle()
        observe(harness, offRouteMeters: Self.onTheLine, after: Self.dwell * 2)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell * 3)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell * 4)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.leftTheTrail, .leftTheTrail])
    }

    @Test("rejoining takes the banner back down")
    func rejoiningWithdrawsTheBanner() async {
        let harness = MovementReminderHarness.harness()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell)
        observe(harness, offRouteMeters: Self.onTheLine, after: Self.dwell * 2)
        await harness.controller.settle()

        #expect(harness.notifier.withdrawn.contains(.leftTheTrail))
    }

    // MARK: What it refuses to conclude

    @Test("an unmatched fix leaves the watch exactly as it was")
    func anUnmatchedFixConcludesNothing() async {
        let harness = MovementReminderHarness.harness()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: nil, after: Self.dwell)
        observe(harness, offRouteMeters: nil, after: Self.dwell * 2)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty, "nothing said the hiker was still off it")
    }

    @Test("a recording suppresses the off-trail reminder")
    func recordingOutranksTheOffTrailReminder() async {
        let harness = MovementReminderHarness.harness()
        // The closure and not a paused recording, which would arm the pause's
        // own watch: this is what the precedence asks.
        harness.controller.hasActiveRecording = { true }

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell)
        await harness.controller.settle()

        #expect(!harness.notifier.postedKinds.contains(.leftTheTrail))
    }

    @Test("the hiker's switch governs it with the rest")
    func respectsTheSwitch() async {
        let harness = MovementReminderHarness.harness()
        harness.defaults.set(false, forKey: SettingsSwitch.movementReminders.key)
        harness.controller.reconcileWithPreferences()

        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell)
        await harness.controller.settle()

        #expect(harness.notifier.posted.isEmpty)
    }

    @Test("ending the walk clears the watch and the banner")
    func endingTheWalkClearsIt() async {
        let harness = MovementReminderHarness.harness()
        observe(harness, offRouteMeters: Self.wellOff, after: 0)
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell)
        await harness.controller.settle()

        harness.controller.walkDidStopFollowing()
        observe(harness, offRouteMeters: Self.wellOff, after: Self.dwell * 2)
        await harness.controller.settle()

        #expect(harness.notifier.withdrawn.contains(.leftTheTrail))
        #expect(
            harness.notifier.postedKinds == [.leftTheTrail],
            "a cleared watch starts a fresh departure rather than resuming one"
        )
    }

    // MARK: The banner itself

    /// ``MovementReminderKind/action`` says why.
    @Test("the off-trail banner offers no button")
    func offersNoButton() {
        #expect(MovementReminderKind.leftTheTrail.action == nil)
        #expect(MovementReminderKind.resumeWalk.action == .resume)
    }
}
