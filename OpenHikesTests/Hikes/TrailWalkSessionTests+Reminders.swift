//
//  TrailWalkSessionTests+Reminders.swift
//  OpenHikesTests
//
//  That a paused walk hands on the matched fixes that keep arriving, which are
//  all it is watched by, and that a pause restored from the sidecar arms the
//  same reminder a tapped one does. See
//  ``MovementReminderController/walkDidPause(trailTitle:atDistance:on:)``.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

extension TrailWalkSessionTests {
    private func remindingSession(
        _ harness: MovementReminderHarness.Harness
    ) -> TrailWalkSession {
        TrailWalkSession(
            context: context,
            reminders: harness.controller,
            clock: clock.read
        )
    }

    @Test("covering the trail with the walk paused posts a reminder")
    func pausedWalkRemindsWhenTheTrailIsCovered() async {
        let harness = MovementReminderHarness.harness()
        let session = remindingSession(harness)
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 2)
        #expect(session.pause())

        // Nineteen more matched fixes a minute apart: about a kilometre of
        // trail, which crosses the five-hundred-metre rule once and is short
        // of the quarter of an hour a second reminder would also need.
        walk(session, hike: walked, profile: profile, from: 2, through: 20)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds == [.resumeWalk])
        #expect(session.phase == .paused, "the reminder asks; it does not resume anything")
    }

    @Test("a walk that backtracked before pausing is anchored where it stopped")
    func backtrackedWalkIsAnchoredAtThePausePosition() async {
        let harness = MovementReminderHarness.harness()
        let session = remindingSession(harness)
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        // Out to the far end of the outbound leg, then back down to near the
        // trailhead.
        walk(session, hike: walked, profile: profile, from: 0, through: 19)
        walk(session, hike: walked, profile: profile, from: 18, through: 6)
        #expect(session.pause())

        // Standing still: the same position, matched again.
        clock.advance(by: 60)
        session.recordForegroundMatch(
            hike: walked,
            profile: profile,
            distance: profile.distances[6]
        )
        await harness.controller.settle()

        #expect(
            harness.notifier.posted.isEmpty,
            "a hiker who has not moved since pausing has not resumed anything"
        )
    }

    @Test("resuming the walk takes its reminder down")
    func resumingTheWalkWithdraws() async {
        let harness = MovementReminderHarness.harness()
        let session = remindingSession(harness)
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 2)
        #expect(session.pause())

        #expect(session.resume())
        await harness.controller.settle()

        #expect(harness.notifier.withdrawn.contains(.resumeWalk))
    }

    @Test("a paused walk restored at launch is watched too")
    func restoredPauseIsArmed() async {
        let harness = MovementReminderHarness.harness()
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        let opening = remindingSession(harness)
        walk(opening, hike: walked, profile: profile, from: 0, through: 2)
        #expect(opening.pause())

        let relaunched = remindingSession(harness)
        relaunched.restoreAtLaunch()
        #expect(relaunched.phase == .paused, "the sidecar is what carries the pause across")
        walk(relaunched, hike: walked, profile: profile, from: 2, through: 20)
        await harness.controller.settle()

        #expect(harness.notifier.postedKinds.contains(.resumeWalk))
    }

    @Test("a stale paused walk closed at launch asks nothing and starts nothing")
    func stalePauseClosedAtLaunchIsNotTakenUp() async throws {
        let harness = MovementReminderHarness.harness()
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        let opening = remindingSession(harness)
        walk(opening, hike: walked, profile: profile, from: 0, through: 5)
        #expect(opening.pause())
        await harness.controller.settle()
        let asked = harness.notifier.authorizationRequests

        clock.advance(by: TrailWalkPolicy.staleAtLaunchAfter + 60)
        let relaunched = remindingSession(harness)
        var starts = 0
        relaunched.walkDidStart = { starts += 1 }
        relaunched.restoreAtLaunch()
        await harness.controller.settle()

        #expect(relaunched.walkedHikeID == nil)
        #expect(try #require(try walks(of: walked).first).endReason == .abandoned)
        #expect(
            harness.notifier.authorizationRequests == asked,
            "nobody is asked for permission on behalf of a closed walk"
        )
        #expect(starts == 0, "a walk closed at launch never started")
    }

    @Test("a match overtaken by a newer one reminds nobody and does not age the walk")
    func overtakenMatchIsRejected() async {
        let harness = MovementReminderHarness.harness()
        let session = remindingSession(harness)
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 14)
        let overtaken = clock.now

        // A newer foreground match, back down the trail, and the Pause taken
        // there — the hiker is standing where this leaves them.
        clock.advance(by: 60)
        session.recordForegroundMatch(hike: walked, profile: profile, distance: profile.distances[4])
        #expect(session.pause())

        // The background feed finally delivers the older fix.
        session.recordBackgroundMatch(
            hike: walked,
            distance: profile.distances[14],
            at: overtaken
        )
        await harness.controller.settle()

        #expect(
            harness.notifier.posted.isEmpty,
            "the hiker moved before the pause, not since it"
        )
        #expect(
            session.record?.lastMatchedAt == clock.now,
            "and a stale fix does not make the walk older than it is"
        )
    }

    /// A fix is accepted for matching up to
    /// ``LocationFixPolicy/foregroundMaximumAge`` after it was taken, so after
    /// the Pause the follow loop can still read one from before it.
    @Test("a foreground fix taken before the pause is not movement since it")
    func prePauseForegroundFixIsRejected() async {
        let harness = MovementReminderHarness.harness()
        let session = remindingSession(harness)
        let walked = hike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 4)
        let lastMatch = clock.now
        clock.advance(by: 60)
        #expect(session.pause())

        // Taken half a minute before the Pause, half a kilometre up the
        // trail, and read by the follow loop twenty seconds after it.
        clock.advance(by: 20)
        session.recordForegroundMatch(
            hike: walked,
            profile: profile,
            distance: profile.distances[14],
            at: lastMatch.addingTimeInterval(30)
        )
        await harness.controller.settle()

        #expect(
            harness.notifier.posted.isEmpty,
            "the hiker walked that stretch before they stopped"
        )
    }
}
