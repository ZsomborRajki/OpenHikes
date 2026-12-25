//
//  TrailWalkEndBoundaryTests.swift
//  OpenHikesTests
//
//  That an ended walk's result keeps the Lock Screen to itself. The fixes do
//  not stop when the walk does, and each carries no walk, as a plain follow's
//  does. Without the session's boundary
//  (``TrailWalkSession/hasEndedWalk(hikeID:)``) the next one puts a second
//  panel beside the result. Leaving the route, or asking to follow the trail
//  again, clears it.
//
//  Hosted by the same App Group probe the other feed suites are.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension WidgetFeedSuites {
@Suite("Trail walk end boundary", .serialized)
final class TrailWalkEndBoundaryTests {
    /// Past the foreground feed's 45-second throttle, so that every fix a test
    /// hands over is one that publishes.
    private static let fixInterval: TimeInterval = 60
    /// So that the last match and the End are not the same instant.
    private static let endDelay: TimeInterval = 1
    /// Good enough to match against the route.
    private static let fixAccuracy: CLLocationAccuracy = 10

    private let container: ModelContainer
    private let context: ModelContext
    private let clock: TestClock
    private let monitor: StubLocationMonitor
    private let tracker: BackgroundTrailTracker
    private let controller: HikeLiveActivityController
    private let presenter: StubHikeActivityPresenter
    private let session: TrailWalkSession
    private let defaults: UserDefaults

    init() throws {
        clock = TestClock()
        monitor = StubLocationMonitor()
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        presenter = StubHikeActivityPresenter()
        controller = HikeLiveActivityController(
            presenter: presenter,
            defaults: defaults,
            clock: clock.read
        )
        tracker = BackgroundTrailTracker(
            container: container,
            monitor: monitor,
            defaults: defaults,
            liveActivityController: controller,
            clock: clock.read
        )
        session = TrailWalkSession(context: context, tracker: tracker, clock: clock.read)
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    /// Saved as well, because the background feed matches against the store.
    private func selectedHike() async throws -> Hike {
        let hike = Fixture.hike(in: context)
        try context.save()
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        return hike
    }

    /// One matched fix, by the path `HikeDetailView`'s follow loop takes: feed
    /// the session, then publish the fix unless it was the one that closed the
    /// walk.
    ///
    /// - Returns: whether this fix completed the walk.
    @discardableResult private func match(_ hike: Hike, profile: RouteProfile, at index: Int) async throws -> Bool {
        clock.advance(by: Self.fixInterval)
        let completed = session.recordForegroundMatch(
            hike: hike,
            profile: profile,
            distance: profile.distances[index]
        )
        if !completed, session.publishes(hikeID: hike.id) {
            let point = try #require(profile.nearestPoint(to: profile.coordinates[index]))
            tracker.publishLiveFix(
                hike: hike,
                profile: profile,
                match: point,
                walk: session.payload(for: hike.id)
            )
        }
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        return completed
    }

    /// Starts a walk and gets it far enough along to be worth keeping.
    private func startWalk(_ hike: Hike, profile: RouteProfile) async throws {
        for index in 0...2 {
            try await match(hike, profile: profile, at: index)
        }
    }

    /// A significant-change fix, delivered as CoreLocation delivers one, and
    /// waited out.
    private func deliverBackgroundFix(at coordinate: CLLocationCoordinate2D) async {
        monitor.deliver(
            CLLocation(
                coordinate: coordinate,
                altitude: 0,
                horizontalAccuracy: Self.fixAccuracy,
                verticalAccuracy: -1,
                course: -1,
                speed: -1,
                timestamp: clock.now
            )
        )
        await tracker.waitForLiveFixPublish()
        await controller.settle()
    }

    @Test("a fix after End starts no second activity")
    func fixAfterEndStartsNothing() async throws {
        let hike = try await selectedHike()
        let profile = RouteProfile(route: hike.route)
        try await startWalk(hike, profile: profile)

        clock.advance(by: Self.endDelay)
        session.end()
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        let afterEnding = presenter.calls.count

        try await match(hike, profile: profile, at: 3)

        #expect(presenter.calls.count == afterEnding, "the result keeps the Lock Screen to itself")
        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)], "the walk's own start, and no other")
        #expect(controller.activeSubject == nil)
        #expect(SharedStore.load()?.liveFix?.timestamp == clock.now, "though the widget still got the fix")
        #expect(SharedStore.load()?.walk == nil, "as an ordinary follow, which is what it is")
    }

    /// No End tap is behind this one, and the hiker stands at the finish for a
    /// run of on-route fixes.
    @Test("the fixes after a completed walk start no second activity")
    func fixesAfterCompletionStartNothing() async throws {
        let hike = try await selectedHike()
        let profile = RouteProfile(route: hike.route)
        let last = profile.coordinates.count - 1
        for index in 0..<last {
            try await match(hike, profile: profile, at: index)
        }

        let completed = try await match(hike, profile: profile, at: last)
        #expect(completed, "precondition: the route's end closes the walk on its own")
        #expect(session.lastEndedWalk?.endReason == .reachedEnd)
        let afterEnding = presenter.calls.count

        // Still at the finish, two fixes later.
        try await match(hike, profile: profile, at: last)
        try await match(hike, profile: profile, at: last)

        #expect(presenter.calls.count == afterEnding, "nothing was asked of ActivityKit")
        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)], "the walk's own start, and no other")
        #expect(controller.activeSubject == nil)
    }

    /// A match under way before there was anything to suppress cannot be
    /// suppressed at its source.
    @Test("a background fix arriving after End starts no second activity")
    func backgroundFixAfterEndStartsNothing() async throws {
        let hike = try await selectedHike()
        let profile = RouteProfile(route: hike.route)
        try await startWalk(hike, profile: profile)

        clock.advance(by: Self.endDelay)
        session.end()
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        let afterEnding = presenter.calls.count

        await deliverBackgroundFix(at: profile.coordinates[3])

        #expect(presenter.calls.count == afterEnding, "nothing was asked of ActivityKit")
        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)], "the walk's own start, and no other")
        #expect(controller.activeSubject == nil)
        #expect(SharedStore.load()?.liveFix != nil, "precondition: the fix was matched and published")
    }

    @Test("a rearmed hike starts a new activity")
    func rearmedHikeStartsANewActivity() async throws {
        let hike = try await selectedHike()
        let profile = RouteProfile(route: hike.route)
        try await startWalk(hike, profile: profile)

        clock.advance(by: Self.endDelay)
        session.end()
        await tracker.waitForLiveFixPublish()
        await controller.settle()

        // Off the trail, the way the follow loop reports it.
        clock.advance(by: Self.fixInterval)
        session.recordOffRoute(hikeID: hike.id)
        tracker.publishLiveFix(hike: hike, profile: profile, match: nil, walk: nil)
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        #expect(controller.activeSubject == nil, "and leaving alone starts nothing")

        // Working along the route, which is walking it and not standing on it.
        try await match(hike, profile: profile, at: 3)
        try await match(hike, profile: profile, at: 4)
        try await match(hike, profile: profile, at: 5)

        #expect(session.walkedHikeID == hike.id, "back on the trail is a new walk")
        #expect(
            presenter.startedSubjects == [.following(hikeID: hike.id), .following(hikeID: hike.id)],
            "which gets a panel of its own"
        )
        #expect(controller.activeSubject == .following(hikeID: hike.id))
    }

    /// The boundary holds for good where the hike is gone. Its screen can still
    /// be up, taking the fixes.
    @Test("a hike deleted on another device starts no new activity, off the trail and back on it")
    func hikeDeletedElsewhereStartsNothing() async throws {
        let hike = try await selectedHike()
        let profile = RouteProfile(route: hike.route)
        try await startWalk(hike, profile: profile)
        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: container) { stored in
            stored.modelContext?.delete(stored)
        }
        await settleDelegateHop(until: "the walk has ended") { [session] in session.walkedHikeID == nil }

        clock.advance(by: Self.fixInterval)
        session.recordOffRoute(hikeID: hike.id)
        tracker.publishLiveFix(hike: hike, profile: profile, match: nil, walk: nil)
        await tracker.waitForLiveFixPublish()
        try await match(hike, profile: profile, at: 3)
        try await match(hike, profile: profile, at: 4)

        #expect(SharedStore.load()?.liveFix != nil, "precondition: the fix was matched and published")
        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)], "the walk's own start, and no other")
        #expect(controller.activeSubject == nil)
    }
}
}
