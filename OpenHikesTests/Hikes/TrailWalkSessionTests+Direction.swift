//
//  TrailWalkSessionTests+Direction.swift
//  OpenHikesTests
//
//  The end of the trail the walk under way is timing, as the session hands it
//  on: to the readout and the payload, to the after-dark reminder, and to a
//  relaunch, which finds the way the walk was going where the last write left
//  it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

extension TrailWalkSessionTests {
    private func climbingHike() -> Hike {
        Fixture.hike(in: context, title: "Summit Path", route: WalkTimeLeftDirectionTests.route)
    }

    /// Feeds one match at `distance`, `seconds` after the last.
    private func match(
        _ session: TrailWalkSession,
        hike: Hike,
        profile: RouteProfile,
        at distance: Double,
        after seconds: TimeInterval = 60
    ) {
        clock.advance(by: seconds)
        session.recordForegroundMatch(hike: hike, profile: profile, distance: distance)
    }

    @Test("a walk that turned back is timed towards the start, at its own pace")
    func aTurnedWalkIsTimedBack() throws {
        let session = session()
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 80)
        walk(session, hike: walked, profile: profile, from: 79, through: 65)

        let record = try #require(session.record)
        let stretch = try #require(profile.climb(from: 0, to: profile.distances[65]))
        let pace = try #require(WalkTimeLeft.paceFactor(
            profile: profile,
            coverage: record.coverage,
            activeSeconds: record.activeSeconds(at: clock.read())
        ))
        // The 6.5 km back to the start, not the 2 km beyond the turn that the
        // walk never covered.
        let signposts = WalkingTimeEstimate.seconds(
            distanceMeters: profile.distances[65],
            ascentMeters: stretch.lossMeters,
            descentMeters: stretch.gainMeters
        )

        let left = try #require(session.secondsLeft())
        #expect(left.isApproximatelyEqual(to: signposts * pace, absoluteTolerance: 0.001))
        #expect(session.payload(for: walked.id)?.secondsLeft == left)
        // And the readout beside it says the distance it times.
        #expect(session.metersLeft.isApproximatelyEqual(to: profile.distances[65], absoluteTolerance: 0.001))
        #expect(session.payload(for: walked.id)?.metersLeft == session.metersLeft)
    }

    /// The dusk is between the two answers: the 2 km the walk never covered
    /// end in daylight and the 6.5 km back do not, so only the way back can
    /// warn.
    @Test("a walk that turned back is warned of a dusk it meets on the way back")
    func aTurnedWalkIsWarnedOfTheWayBack() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        var dusk: Date?
        let session = TrailWalkSession(
            context: context,
            reminders: harness.controller,
            clock: clock.read,
            daylight: { _, _, _ in WeatherDaylight(civilDusk: dusk) }
        )
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 80)
        walk(session, hike: walked, profile: profile, from: 79, through: 65)

        let record = try #require(session.record)
        let position = profile.distances[65]
        let pace = try #require(WalkTimeLeft.paceFactor(
            profile: profile,
            coverage: record.coverage,
            activeSeconds: record.activeSeconds(at: clock.read())
        ))
        let down = try #require(profile.climb(from: 0, to: position))
        let atPace = { (meters: Double) in
            WalkingTimeEstimate.seconds(
                distanceMeters: meters,
                ascentMeters: down.lossMeters,
                descentMeters: down.gainMeters
            ) * pace
        }
        let uncovered = atPace(record.routeDistanceMeters - record.coverage.coveredMeters)
        let wayBack = atPace(position)
        #expect(wayBack - uncovered > 20 * 60, "precondition: room for a minute's drift either side of dusk")
        dusk = clock.read().addingTimeInterval(60 + (uncovered + wayBack) / 2)

        match(session, hike: walked, profile: profile, at: position)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [.afterDark])
    }

    /// A walk confirmed by movement has moved further than a turn.
    @Test("a walk that starts by moving starts knowing which way")
    func aConfirmedWalkKnowsItsWay() throws {
        let session = session()
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 60, through: 57)

        #expect(try #require(session.record).coverage.direction == .towardsStart)
    }

    /// Down from the 3 km point to the 1.5 km point the walk ends in daylight.
    /// Then the hiker turns for the summit, with 1000 m still to climb. Dusk
    /// sits between the two finishes.
    @Test("a turn towards the climb that ends after dusk is warned of")
    func aTurnTowardsTheClimbIsWarned() async {
        let harness = MovementReminderHarness.harness(clock: clock)
        let dusk = clock.read().addingTimeInterval(175 * 60)
        let session = TrailWalkSession(
            context: context,
            reminders: harness.controller,
            clock: clock.read,
            daylight: { _, _, _ in WeatherDaylight(civilDusk: dusk) }
        )
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)

        walk(session, hike: walked, profile: profile, from: 30, through: 15)
        await harness.controller.settle()
        #expect(harness.notifier.posted.isEmpty, "on the way down, the walk ends in daylight")

        walk(session, hike: walked, profile: profile, from: 16, through: 18)
        await harness.controller.settle()
        #expect(harness.notifier.postedKinds == [.afterDark])
    }

    /// A minute between fixes is past the write cadence, so the sidecar is up
    /// to date. The first fix after the relaunch is a backstep, too short to
    /// turn a walk the sidecar says is going down.
    @Test("a relaunch finds the way the walk was going in the sidecar")
    func aRelaunchKeepsTheWay() throws {
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        let first = session()
        walk(first, hike: walked, profile: profile, from: 0, through: 80)
        walk(first, hike: walked, profile: profile, from: 79, through: 65)
        #expect(try #require(walked.walkInProgress).coverage.direction == .towardsStart)

        let relaunched = session()
        relaunched.restoreAtLaunch()
        #expect(try #require(relaunched.record).coverage.direction == .towardsStart)

        match(relaunched, hike: walked, profile: profile, at: profile.distances[65] + 40)
        let coverage = try #require(relaunched.record).coverage
        #expect(coverage.direction == .towardsStart)
        let ahead = try #require(WalkTimeLeft.climbAhead(
            profile: profile,
            position: profile.distances[65] + 40,
            coverage: coverage
        ))
        #expect(ahead.gainMeters.isApproximatelyEqual(to: 0, absoluteTolerance: 0.001))
    }

    /// The write is at the cadence, so a relaunch can lose the last of it.
    /// What a turn counts from is written with the way, so the first fix after
    /// the relaunch is enough.
    @Test("a turn the last write missed is caught by the first fix after a relaunch")
    func aRelaunchCatchesAnUnwrittenTurn() throws {
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        let first = session()
        walk(first, hike: walked, profile: profile, from: 0, through: 80)
        let top = profile.distances[80]

        match(first, hike: walked, profile: profile, at: top - 50, after: 10)
        match(first, hike: walked, profile: profile, at: top - 100, after: 10)
        #expect(try #require(first.record).coverage.direction == .towardsStart)
        #expect(
            try #require(walked.walkInProgress).coverage.direction == .towardsEnd,
            "precondition: the turn is inside the write window"
        )

        let relaunched = session()
        relaunched.restoreAtLaunch()
        match(relaunched, hike: walked, profile: profile, at: top - 110, after: 10)

        #expect(try #require(relaunched.record).coverage.direction == .towardsStart)
    }

    /// The hiker turned on the way to the pause, and a fix behind the pause
    /// spot does not change the way either.
    @Test("a pause keeps the way the walk was going")
    func aPauseKeepsTheWay() throws {
        let session = session()
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 0, through: 80)
        walk(session, hike: walked, profile: profile, from: 79, through: 65)

        session.pause()
        clock.advance(by: 600)
        session.resume()
        match(session, hike: walked, profile: profile, at: profile.distances[70])
        #expect(try #require(session.record).coverage.direction == .towardsStart, "a fix is no turn after a break")

        match(session, hike: walked, profile: profile, at: profile.distances[70] + 74)
        #expect(try #require(session.record).coverage.direction == .towardsStart)
        match(session, hike: walked, profile: profile, at: profile.distances[70] + 80)
        #expect(try #require(session.record).coverage.direction == .towardsEnd)
    }

    /// On the way down, the hiker stands at the 1.5 km point while fixes good
    /// to 60 m swing 55 m either side of them. Read as a turn towards the
    /// summit, whose climb ends after dusk, a swing would spend the
    /// once-a-walk warning on a hiker going nowhere.
    ///
    /// Settled after every fix, because the next swing down withdraws the
    /// warning before it is posted.
    @Test("fixes wandering at a standstill on the way down do not warn of dusk")
    func aStandstillIsNotWarned() async throws {
        let harness = MovementReminderHarness.harness(clock: clock)
        let dusk = clock.read().addingTimeInterval(175 * 60)
        let session = TrailWalkSession(
            context: context,
            reminders: harness.controller,
            clock: clock.read,
            daylight: { _, _, _ in WeatherDaylight(civilDusk: dusk) }
        )
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        walk(session, hike: walked, profile: profile, from: 30, through: 15)

        for swing in [55.0, -55, 55, -55, 55, -55] {
            clock.advance(by: 60)
            session.recordForegroundMatch(
                hike: walked,
                profile: profile,
                distance: profile.distances[15] + swing,
                accuracy: 60
            )
            await harness.controller.settle()
            #expect(try #require(session.record).coverage.direction == .towardsStart, "at \(swing)")
        }
        #expect(harness.notifier.posted.isEmpty)
    }

    /// The run that starts a walk is the way it is going, however good its
    /// fixes. From the fix that starts it, a turn is weighed like any other:
    /// 100 m back on fixes good to 60 m is not one yet.
    @Test(
        "a walk started on uncertain fixes knows its way, and weighs its first turn against them",
        arguments: [1.0, -1.0]
    )
    func aStartedWalkWeighsItsFirstTurn(way: Double) throws {
        let onward: RouteTravelDirection = way > 0 ? .towardsEnd : .towardsStart
        let back: RouteTravelDirection = way > 0 ? .towardsStart : .towardsEnd
        let session = session()
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        let origin = profile.distances[way > 0 ? 10 : 50]
        for step in [0.0, 80, 110] {
            clock.advance(by: 60)
            session.recordForegroundMatch(hike: walked, profile: profile, distance: origin + way * step, accuracy: 60)
        }
        #expect(try #require(session.record, "precondition: the walk started").coverage.direction == onward)

        clock.advance(by: 60)
        session.recordForegroundMatch(hike: walked, profile: profile, distance: origin + way * 10, accuracy: 60)
        #expect(try #require(session.record).coverage.direction == onward)
        clock.advance(by: 60)
        session.recordForegroundMatch(hike: walked, profile: profile, distance: origin - way * 10, accuracy: 60)
        #expect(try #require(session.record).coverage.direction == back)
    }

    /// By the rule that measures the distance left, so that the widget's wide
    /// line and that figure cannot name two different ends.
    @Test("the payload says which way the walk is going, and its distance left is to that end")
    func thePayloadSaysTheWay() throws {
        let session = session()
        let walked = climbingHike()
        let profile = RouteProfile(route: walked.route)
        #expect(session.start(hike: walked, profile: profile))
        #expect(
            try #require(session.payload(for: walked.id)).direction == nil,
            "no match has said where the hiker is yet"
        )

        walk(session, hike: walked, profile: profile, from: 0, through: 80)
        let up = try #require(session.payload(for: walked.id))
        #expect(up.direction == .towardsEnd)
        #expect(up.metersLeft == session.metersLeft)

        walk(session, hike: walked, profile: profile, from: 79, through: 65)
        let down = try #require(session.payload(for: walked.id))
        #expect(down.direction == .towardsStart)
        #expect(down.metersLeft == session.metersLeft)
        #expect(session.metersLeft.isApproximatelyEqual(to: profile.distances[65], absoluteTolerance: 0.001))
    }
}
