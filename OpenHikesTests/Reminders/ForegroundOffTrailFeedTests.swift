//
//  ForegroundOffTrailFeedTests.swift
//  OpenHikesTests
//
//  That a departure the hike screen's follow loop matches reaches the
//  reminder: through `publishLiveFix` and the walk session, to
//  ``MovementReminderController``. Every fix has to arrive, and not only the
//  ones the widget's throttle lets through, or the dwell is timed from
//  whichever fix was published. When the reminder speaks, given the distances,
//  is `MovementReminderControllerTests+OffTrail`'s.
//
//  Hosted by the widget-feed parent because `publishLiveFix` writes the App
//  Group snapshot.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension WidgetFeedSuites {
@Suite("Foreground off-trail feed", .serialized)
final class ForegroundOffTrailFeedTests {
    /// Well inside the foreground feed's 45-second throttle, so that the dwell
    /// counts every fix and not every publish.
    private static let fixInterval: TimeInterval = 10
    /// So that each match clears the throttle.
    private static let walkStartInterval: TimeInterval = 60
    /// Past ``MovementReminderPolicy/offTrailMeters``, and past the follow
    /// threshold the screen draws within.
    private static let wellOff = 400.0
    private static let fixesPerDwell = Int(MovementReminderPolicy.offTrailDwell / fixInterval)

    private let context: ModelContext
    private let clock: TestClock
    private let tracker: BackgroundTrailTracker
    private let session: TrailWalkSession
    private let reminders: MovementReminderHarness.Harness
    private let defaults: UserDefaults

    init() throws {
        clock = TestClock()
        let container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        tracker = BackgroundTrailTracker(
            container: container,
            monitor: StubLocationMonitor(),
            defaults: defaults,
            clock: clock.read
        )
        reminders = MovementReminderHarness.harness()
        session = TrailWalkSession(
            context: context,
            tracker: tracker,
            reminders: reminders.controller,
            clock: clock.read
        )
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    private func walkingHike() async throws -> (Hike, RouteProfile) {
        let hike = Fixture.hike(in: context)
        try context.save()
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        let profile = RouteProfile(route: hike.route)
        for index in 0...2 {
            clock.advance(by: Self.walkStartInterval)
            try follow(hike, profile: profile, onRouteAt: index)
        }
        try #require(session.isWalking(hike.id), "precondition: the walk has started")
        return (hike, profile)
    }

    /// The path `HikeDetailView.updateLiveFollow` takes for a fix on the line:
    /// extend the walk, then publish the match.
    private func follow(_ hike: Hike, profile: RouteProfile, onRouteAt index: Int) throws {
        let match = try #require(profile.nearestPoint(to: profile.coordinates[index]))
        let completed = session.recordForegroundMatch(
            hike: hike,
            profile: profile,
            distance: match.distanceAlongRoute
        )
        guard !completed, session.publishes(hikeID: hike.id) else { return }
        tracker.publishLiveFix(hike: hike, profile: profile, match: match, walk: session.payload(for: hike.id))
    }

    /// The path it takes for a fix ``wellOff`` from the line: the tracker is
    /// handed the match itself, however far off.
    private func follow(_ hike: Hike, profile: RouteProfile, offRouteAfter seconds: TimeInterval) {
        clock.advance(by: seconds)
        let match = (
            distanceAlongRoute: profile.distances[2],
            offRouteMeters: Self.wellOff,
            coordinate: profile.coordinates[2]
        )
        session.recordOffRoute(hikeID: hike.id)
        guard session.publishes(hikeID: hike.id) else { return }
        tracker.publishLiveFix(hike: hike, profile: profile, match: match, walk: session.payload(for: hike.id))
    }

    /// Stays off the line for one dwell, a fix every ``fixInterval``, and
    /// answers what the hiker was told just short of it.
    private func leaveForADwell(_ hike: Hike, profile: RouteProfile) async -> [MovementReminderKind] {
        follow(hike, profile: profile, offRouteAfter: Self.fixInterval)
        for _ in 1..<Self.fixesPerDwell {
            follow(hike, profile: profile, offRouteAfter: Self.fixInterval)
        }
        await reminders.controller.settle()
        let beforeTheDwell = reminders.notifier.postedKinds
        follow(hike, profile: profile, offRouteAfter: Self.fixInterval)
        await reminders.controller.settle()
        await tracker.waitForLiveFixPublish()
        return beforeTheDwell
    }

    @Test("a departure the detail view matches reminds the hiker once the dwell is up")
    func departureReachesTheReminder() async throws {
        let (hike, profile) = try await walkingHike()

        let beforeTheDwell = await leaveForADwell(hike, profile: profile)

        #expect(beforeTheDwell.isEmpty, "one fix short of the dwell is not yet a departure")
        #expect(reminders.notifier.postedKinds == [.leftTheTrail])
        #expect(
            SharedStore.load()?.liveFix == nil,
            "the fix that reached the reminder still draws no position on the widget"
        )
    }

    @Test("rejoining takes the reminder down and re-arms it for the next departure")
    func rejoiningRearmsTheReminder() async throws {
        let (hike, profile) = try await walkingHike()
        _ = await leaveForADwell(hike, profile: profile)

        clock.advance(by: Self.fixInterval)
        try follow(hike, profile: profile, onRouteAt: 3)
        await reminders.controller.settle()
        #expect(reminders.notifier.withdrawn.contains(.leftTheTrail))

        _ = await leaveForADwell(hike, profile: profile)
        #expect(reminders.notifier.postedKinds == [.leftTheTrail, .leftTheTrail])
    }
}
}
