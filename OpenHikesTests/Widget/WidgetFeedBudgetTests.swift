//
//  WidgetFeedBudgetTests.swift
//  OpenHikesTests
//
//  How often the widget is told, because WidgetKit throttles a widget that
//  overruns its day's reloads, and what telling it costs the main actor.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

extension WidgetFeedSuites {
@Suite("Feed budget", .serialized)
final class WidgetFeedBudgetTests {
    private let container: ModelContainer
    private let context: ModelContext
    private let tracker: BackgroundTrailTracker
    private let defaults: UserDefaults

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        tracker = BackgroundTrailTracker(container: container, defaults: defaults)
        SharedStore.clear()
        try? SharedStore.clearRecording()
    }

    deinit {
        SharedStore.clear()
        try? SharedStore.clearRecording()
    }

    /// A five-hour recording at 1 Hz, which makes every per-point cost
    /// visible.
    private static let longRoute: [RouteCoordinate] = (0..<18_000).map { step in
        let t = Double(step)
        return RouteCoordinate(
            latitude: 47.63 + t * 1e-5,
            longitude: 12.86 + t * 5e-6,
            elevation: 600 + 300 * sin(t / 2000),
            timestamp: Date(timeIntervalSince1970: 1_750_000_000 + t)
        )
    }

    /// In the middle, so that a match has the route to search on either side.
    private static let midpointIndex = longRoute.count / 2

    private func milliseconds(_ work: () -> Void) -> Double {
        let start = ContinuousClock.now
        work()
        return Double((ContinuousClock.now - start).components.attoseconds) / 1e15
    }

    /// The budget of every measurement here: profiling the same route once,
    /// which is the route-sized work these paths keep off the main actor.
    /// Compared with a rebuild on the same machine, because a number of
    /// milliseconds would be a statement about the host and its sanitizer.
    ///
    /// It catches such work done synchronously *before* the hop. Delegated
    /// work on the main actor trips `assertOffMainThread`, and
    /// ``offMainSeamLeavesTheMainThread`` pins the hop itself.
    private func routeRebuildMilliseconds() -> Double {
        bestOfThree { _ = RouteProfile(route: Self.longRoute) }
    }

    /// The cheapest of three runs, because a shared runner can take the thread
    /// away for milliseconds, and the work these budgets catch is in every
    /// run. Only where each run costs the same: a publish that stores the
    /// trail takes a cheaper branch the second time, so those are measured
    /// once.
    private func bestOfThree(_ work: () -> Void) -> Double {
        (0..<3).map { _ in milliseconds(work) }.min() ?? .infinity
    }

    // MARK: Reload budget

    /// GPS noise at the edge of the follow threshold flips the status, and a
    /// flip passes the 45-second throttle. `statusFlipInterval` is the floor
    /// under it.
    @Test("flapping on and off the trail can't spend the whole reload budget")
    func statusFlappingIsBounded() async throws {
        let hike = Fixture.hike(in: context)
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let onRoute = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        let offRoute = try #require(
            profile.nearestPoint(to: CLLocationCoordinate2D(latitude: 37.3350, longitude: -122.0200))
        )
        #expect(
            offRoute.offRouteMeters > RouteProfile.followMatchThresholdMeters,
            "precondition: the second fix reads as off the trail"
        )

        // Twenty polls — twenty seconds of walking, well inside one 45 s window.
        var writes = 0
        var previous = SharedStore.load()?.updatedAt
        for step in 0..<20 {
            tracker.publishLiveFix(
                hike: hike,
                profile: profile,
                match: step.isMultiple(of: 2) ? onRoute : offRoute
            )
            await tracker.waitForLiveFixPublish()
            let now = SharedStore.load()?.updatedAt
            if now != previous { writes += 1 }
            previous = now
        }

        #expect(writes <= 2, "one window, at most a first flip and a recovery")
    }

    /// Through the real tracker and both of its redraws, the selection's and
    /// the live fix's, so that one that went round the gate to `WidgetCenter`
    /// fails here.
    @Test("the trail feed spends no reload while a recording owns the widget")
    func recordingOwnershipSuppressesTrailReloads() async throws {
        let reloads = WidgetReloadSpy()
        let gatedTracker = BackgroundTrailTracker(
            container: container,
            defaults: defaults,
            widgetReload: reloads.reload
        )
        let hike = Fixture.hike(in: context)
        let profile = RouteProfile(route: hike.route)
        let onRoute = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        let offRoute = try #require(
            profile.nearestPoint(to: CLLocationCoordinate2D(latitude: 37.3350, longitude: -122.0200))
        )

        gatedTracker.hikeSelectionChanged(to: hike)
        await gatedTracker.waitForSelectionPublish()
        #expect(reloads.count == 1, "precondition: publishing a selection redraws the widget")

        // From here the widget draws the recording.
        try SharedStore.saveRecording(Self.recording())
        defer { try? SharedStore.clearRecording() }
        gatedTracker.publishLiveFix(hike: hike, profile: profile, match: onRoute)
        await gatedTracker.waitForLiveFixPublish()

        // The write landed, so what held the redraw back is the gate and not
        // the throttle.
        #expect(
            SharedStore.load()?.liveFix != nil,
            "the write still lands — it is only the redraw that waits"
        )
        #expect(reloads.count == 1, "the recording owns the widget")

        // Off-route, a status flip, so that the throttle does not drop this
        // one.
        try SharedStore.saveRecording(Self.recording(isCapturingFixes: false))
        gatedTracker.publishLiveFix(hike: hike, profile: profile, match: offRoute)
        await gatedTracker.waitForLiveFixPublish()
        #expect(reloads.count == 1, "a paused recording owns the widget too")

        // A selection, because selections are not throttled, and it is the
        // second of the two redraws.
        try SharedStore.clearRecording()
        gatedTracker.hikeSelectionChanged(to: Fixture.hike(in: context, title: "Next"))
        await gatedTracker.waitForSelectionPublish()
        #expect(reloads.count == 2, "the selection is the widget's again")
    }

    private static func recording(
        isCapturingFixes: Bool = true
    ) -> SharedRecordingSnapshot {
        SharedRecordingSnapshot(
            sessionID: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_750_000_000),
            distanceMeters: 900,
            pointCount: 180,
            polyline: [
                .init(latitude: 47.6300, longitude: 12.8600),
                .init(latitude: 47.6320, longitude: 12.8620),
            ],
            isCapturingFixes: isCapturingFixes
        )
    }

    /// Leaving the trail takes a wider distance than rejoining it.
    @Test("noise around the follow threshold isn't a status change")
    func thresholdNoiseIsNotAFlip() async throws {
        let hike = Fixture.hike(in: context)
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let onRoute = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: onRoute)
        await tracker.waitForLiveFixPublish()

        // Past the follow threshold, and inside the wider one.
        let marginal = (
            distanceAlongRoute: onRoute.distanceAlongRoute,
            offRouteMeters: RouteProfile.followMatchThresholdMeters + 1,
            coordinate: onRoute.coordinate
        )
        var previous = SharedStore.load()?.updatedAt
        var writes = 0
        for _ in 0..<10 {
            tracker.publishLiveFix(hike: hike, profile: profile, match: marginal)
            await tracker.waitForLiveFixPublish()
            let now = SharedStore.load()?.updatedAt
            if now != previous { writes += 1 }
            previous = now
        }

        #expect(writes == 0, "a metre past the threshold is noise, not a departure")
        #expect(SharedStore.load()?.liveFix != nil, "and the hiker is still shown on the trail")
    }

    @Test("a first loss of the trail is still published immediately")
    func firstStatusChangeStillBypassesTheThrottle() async throws {
        let hike = Fixture.hike(in: context)
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let onRoute = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: onRoute)
        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix != nil)

        tracker.publishLiveFix(hike: hike, profile: profile, match: nil)
        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix == nil)
    }

    // MARK: Main-actor cost

    /// Only the snapshot of the hike's values belongs on the main actor.
    @Test("selecting a long trail doesn't spend a frame on the main actor")
    func selectionStaysInsideAFrame() async {
        let hike = Fixture.hike(in: context, title: "Five hours", route: Self.longRoute)

        let budget = routeRebuildMilliseconds()
        // Selecting the selected hike runs the same main-actor path, so the
        // three runs measure one thing.
        let elapsed = bestOfThree { tracker.hikeSelectionChanged(to: hike) }
        #expect(
            elapsed < budget,
            """
            selection should only snapshot values and schedule the publication: \
            \(elapsed) ms against a \(budget) ms route rebuild
            """
        )
        await tracker.waitForSelectionPublish()
        #expect(SharedStore.load()?.hikeID == hike.id, "precondition: it really published")
    }

    /// With nothing stored for the trail, publishing has to rebuild it, the
    /// expensive branch and the one a relaunch takes.
    @Test("publishing a fix onto a trail the store doesn't hold stays inside a frame")
    func publishingRebuildStaysInsideAFrame() async throws {
        let hike = Fixture.hike(in: context, title: "Five hours", route: Self.longRoute)
        let profile = RouteProfile(route: hike.route)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[Self.midpointIndex]))
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        // As after a relaunch: the hike is tracked and nothing is stored for
        // it.
        SharedStore.clear()

        let budget = routeRebuildMilliseconds()
        let elapsed = milliseconds { tracker.publishLiveFix(hike: hike, profile: profile, match: match) }

        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix != nil, "precondition: it really did publish")
        #expect(
            elapsed < budget,
            """
            the load, the rebuild, the encode and the App Group write all belong off the main actor: \
            \(elapsed) ms against a \(budget) ms route rebuild
            """
        )
    }

    /// A significant-change launch has no profile in memory, so the route is
    /// read back and rebuilt before the fix can be matched.
    @Test("matching a background fix against a long route stays inside a frame")
    func backgroundFixStaysInsideAFrame() async throws {
        let hike = Fixture.hike(in: context, title: "Five hours", route: Self.longRoute)
        try context.save()
        defaults.set(hike.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        let monitor = StubLocationMonitor()
        // Held for the whole test, because the monitor's delegate is weak, as
        // CoreLocation's is.
        let relaunched = BackgroundTrailTracker(container: container, monitor: monitor, defaults: defaults)
        let profile = RouteProfile(route: hike.route)
        let location = CLLocation(
            coordinate: profile.coordinates[Self.midpointIndex],
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: -1,
            course: -1,
            speed: -1,
            timestamp: .now
        )

        let budget = routeRebuildMilliseconds()
        let elapsed = milliseconds { monitor.deliver(location) }

        await relaunched.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix != nil, "precondition: it really did publish")
        #expect(
            elapsed < budget,
            """
            the delegate callback should judge the fix and schedule, not read and profile 18,000 points: \
            \(elapsed) ms against a \(budget) ms route rebuild
            """
        )
    }

    /// A seam without its `@concurrent` or `nonisolated` fails here, and not
    /// as a slow frame in the field.
    @Test("the widget feed's hop off the main actor really leaves the main thread")
    func offMainSeamLeavesTheMainThread() async {
        // `Thread.isMainThread` is unavailable from an `async` context.
        #expect(pthread_main_np() != 0, "the bug needs a main-actor caller to reproduce")

        let ranOnMainThread = await BackgroundTrailTracker.offMainThread { pthread_main_np() != 0 }

        #expect(!ranOnMainThread)
    }

    /// Another elevation range, so that a rebuild from the hike would show.
    @Test("publishing a fix doesn't rebuild a route profile the caller already has")
    func publishDoesNotRebuildTheProfile() async throws {
        let hike = Fixture.hike(in: context, title: "Five hours", route: Self.longRoute)
        let suppliedRoute = Self.longRoute.map { coordinate in
            RouteCoordinate(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                elevation: coordinate.elevation.map { $0 + 10_000 },
                timestamp: coordinate.timestamp
            )
        }
        let profile = RouteProfile(route: suppliedRoute)
        #expect(profile.elevation != RouteProfile(route: hike.route).elevation)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[9000]))

        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        // As after a relaunch: the hike is tracked and nothing is stored for
        // it.
        SharedStore.clear()

        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.liveFix != nil, "precondition: it really did publish")
        #expect(snapshot.elevationLowMeters == profile.elevation.lowMeters)
        #expect(snapshot.elevationHighMeters == profile.elevation.highMeters)
        #expect(snapshot.elevationGainMeters == profile.elevation.gainMeters)
    }
    }
}
