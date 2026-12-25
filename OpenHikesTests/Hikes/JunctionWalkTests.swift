//
//  JunctionWalkTests.swift
//  OpenHikesTests
//
//  One walk, with the location feed the junction warnings keep running
//  in a pocket and Background Trail Tracking off.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Testing

@MainActor
@Suite("Walk progress from junction warnings", .enabled(if: SharedStoreProbe.isAvailable))
final class JunctionWalkTests {
    private let clock = TestClock()
    private let container: ModelContainer
    private let hike: Hike
    private let tracker: BackgroundTrailTracker
    private let presenter = StubHikeActivityPresenter()
    private let activity: HikeLiveActivityController
    private let defaults = Scratch.defaults()
    private let session: TrailWalkSession
    private let monitor = StubLocationMonitor()
    private let reminders: MovementReminderHarness.Harness
    private let guide: JunctionGuide
    private let feed = HeldJunctionFeed()

    init() throws {
        SharedStore.clear()
        container = try Fixture.modelContainer()
        let context = container.mainContext
        hike = Fixture.hike(in: context, title: "Fork Trail", route: JunctionFixture.route)
        try context.save()
        let settings = defaults
        try #require(!settings.isOn(.backgroundTracking))
        settings.set(true, forKey: SettingsSwitch.liveActivities.key)
        activity = HikeLiveActivityController(
            presenter: presenter, defaults: settings, clock: clock.read, lifecycleCenter: NotificationCenter()
        )
        tracker = BackgroundTrailTracker(
            container: container,
            monitor: monitor,
            regionMonitor: FakeTrailRegionMonitor(),
            defaults: defaults,
            liveActivityController: activity,
            clock: clock.read,
            widgetReload: TrailWidgetReload(reload: { /* no redraw */ }),
            basemaps: TrailBasemapRenderer()
        )
        reminders = MovementReminderHarness.harness(clock: clock)
        session = TrailWalkSession(
            context: context,
            tracker: tracker,
            reminders: reminders.controller,
            clock: clock.read
        )
        guide = JunctionGuide(
            walk: session,
            graph: ScriptedTrailGraph(JunctionFixture.fork),
            defaults: defaults,
            feed: feed,
            voice: HeardJunctionVoice()
        )
    }

    deinit {
        SharedStore.clear()
    }

    private func start() async throws {
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        try #require(session.start(hike: hike, profile: RouteProfile(route: hike.route)))
        guide.toggle()
        await settleDelegateHop(until: "the guide starts listening") { self.feed.isRunning }
        await move(0, -400)
        try #require(session.record?.lastMatchedAt == clock.now)
    }

    private func fix(_ east: Double, _ north: Double, age: TimeInterval = 0) -> CLLocation {
        CLLocation(
            coordinate: JunctionFixture.at(east, north),
            altitude: 600,
            horizontalAccuracy: 10,
            verticalAccuracy: -1,
            timestamp: clock.now.addingTimeInterval(-age)
        )
    }

    private func move(_ east: Double, _ north: Double, after seconds: TimeInterval = 10) async {
        clock.advance(by: seconds)
        feed.send(fix(east, north))
        await tracker.waitForLiveFixPublish()
    }

    @Test("Ten-meter fixes move the walk and the widget once per hundred meters without Always access")
    func progress() async throws {
        try await start()
        let before = session.record
        let left = session.metersLeft
        for step in 1...9 { await move(0, -400 + Double(step) * 10) }
        #expect(session.record == before)

        clock.advance(by: 20)
        let location = fix(0, -290, age: 2)
        feed.send(location)
        await tracker.waitForLiveFixPublish()
        #expect(session.record?.lastMatchedAt == location.timestamp)
        #expect(tracker.lastMatchedFix?.location.horizontalAccuracy == location.horizontalAccuracy)
        #expect(session.coveredFraction > 0)
        #expect(session.metersLeft.isApproximatelyEqual(to: left - 110, absoluteTolerance: 5))
        #expect(SharedStore.load()?.walk?.coveredFraction == session.coveredFraction)
        await activity.settle()
        #expect(presenter.updatedStates.last?.coveredFractionComplete == session.coveredFraction)
        #expect(monitor.alwaysAccessRequests == 0)
        #expect(!monitor.isMonitoring)
    }

    @Test("The guide, the map and significant changes cannot count a move twice or move the walk back")
    func overlappingFeeds() async throws {
        try await start()
        let start = session.record
        clock.advance(by: 10)
        tracker.hikerMoved(to: fix(0, -380))
        clock.advance(by: 10)
        monitor.deliver(fix(0, -360))
        await tracker.waitForLiveFixPublish()
        #expect(session.record == start)

        clock.advance(by: 100)
        tracker.hikerMoved(to: fix(0, -250))
        await tracker.waitForLiveFixPublish()
        let afterMap = session.record
        try #require(afterMap != start)
        feed.send(fix(0, -100, age: 1))
        await move(0, -230)
        #expect(session.record == afterMap)
        await move(0, -230, after: LocationManager.moveInterval)
        #expect(session.record?.lastMatchedAt == clock.now)
    }

    @Test("A hike screen claims the fixes only while its location feed runs")
    func hikeScreenFollows() async throws {
        try await start()
        let before = session.record
        await tracker.whileScreenFollows(hike.id, isMatching: { true }, {
            await move(0, -250)
            #expect(session.record == before)
        })
        await move(0, -240)
        #expect(session.record?.lastMatchedAt == clock.now)
    }

    @Test("The last fix before parking can earn the off-trail warning and question")
    func offTrail() async throws {
        try await start()
        await move(970, -200)
        #expect(feed.isRunning)
        #expect(session.offTrailQuestion == nil)
        await move(1020, -200, after: MovementReminderPolicy.offTrailDwell + 1)
        #expect(!feed.isRunning)
        #expect(session.offTrailQuestion?.hikeID == hike.id)
        await settleDelegateHop(until: "the off-trail warning posts") {
            self.reminders.notifier.postedKinds.contains(.leftTheTrail)
        }
    }

    @Test("A pocketed walk counts a stretch longer than the gap limit and finishes inside the last hundred meters")
    func finish() async throws {
        try await start()
        await move(0, -200)
        await move(0, 0)
        await move(-70, 200)
        await move(-119, 340)
        try #require(session.isWalking(hike.id))
        #expect(session.metersLeft < 100)

        await move(-140, 400)
        #expect(session.walkedHikeID == nil)
        let walks = try container.mainContext.fetch(FetchDescriptor<HikeWalk>())
        #expect(walks.map(\.endReason) == [.reachedEnd])
        await settleDelegateHop(until: "the finished walk stops the guide") { !self.feed.isRunning }
    }

    @Test("An end across a GPX break counts the meters walked, regardless of the gap on the map")
    func finishBeforeGap() async throws {
        var resumed = RouteCoordinate(JunctionFixture.at(300, 400))
        resumed.boundary = .paused
        let route = JunctionFixture.route + [resumed, RouteCoordinate(JunctionFixture.at(300, 420))]
        hike.replaceRoute(with: route)
        hike.distanceMeters = RouteProfile(route: route).totalDistanceMeters
        try container.mainContext.save()
        try await start()
        await move(0, -200)
        await move(0, 0)
        await move(-70, 200)
        await move(-119, 340)
        try #require(session.metersLeft > TrailWalkPolicy.reachedEndProximityMeters && session.metersLeft < 100)

        // About 64 m from the previous fix and over 400 m from the last
        // coordinate, with only 20 m of trail after the break.
        await move(-140, 400)
        let walks = try container.mainContext.fetch(FetchDescriptor<HikeWalk>())
        #expect(walks.map(\.endReason) == [.reachedEnd])
    }

    @Test("A fix queued before Pause cannot advance the paused walk")
    func pause() async throws {
        try await start()
        let before = session.record?.lastMatchedAt
        clock.advance(by: 120)
        feed.send(fix(0, -250))
        try #require(session.pause())
        await tracker.waitForLiveFixPublish()
        #expect(session.record?.lastMatchedAt == before)
        #expect(SharedStore.load()?.walk?.state == .paused)
    }

    @Test("An overlapping return can finish even when the guide still sees the outbound leg")
    func finishOnReturn() async throws {
        let end = JunctionFixture.at(0, -200)
        let route = JunctionFixture.route + [JunctionFixture.at(0, 0), end].map(RouteCoordinate.init)
        let profile = RouteProfile(route: route)
        hike.replaceRoute(with: route)
        hike.distanceMeters = profile.totalDistanceMeters
        try container.mainContext.save()
        try await start()
        // The guide last saw the foot of the stem. The walk followed the
        // entire left arm out and back while the hike screen was up.
        for distance in profile.distances.dropFirst().dropLast() {
            clock.advance(by: 120)
            session.recordForegroundMatch(hike: hike, profile: profile, distance: distance, at: clock.now)
        }
        for north in [-140.0, -200.0] {
            clock.advance(by: 60)
            feed.send(CLLocation(
                coordinate: JunctionFixture.at(0, north),
                altitude: 600,
                horizontalAccuracy: 10,
                verticalAccuracy: -1,
                course: 180,
                speed: 1,
                timestamp: clock.now
            ))
            await tracker.waitForLiveFixPublish()
            if north == -140 {
                try #require(session.metersLeft.isApproximatelyEqual(to: 60, absoluteTolerance: 5))
            }
        }
        let walks = try container.mainContext.fetch(FetchDescriptor<HikeWalk>())
        #expect(walks.map(\.endReason) == [.reachedEnd])
    }

    @Test("A pre-pause fix drained after Resume cannot move the widget or suppress the next fix")
    func resumeBeforeMatching() async throws {
        try await start()
        let before = try #require(SharedStore.load()?.liveFix)
        let reference = defaults.double(forKey: SettingsKey.lastMatchedDistance)
        clock.advance(by: 120)
        feed.send(fix(0, -250))
        try #require(session.pause())
        clock.advance(by: 10)
        try #require(session.resume())
        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix == before)
        #expect(defaults.double(forKey: SettingsKey.lastMatchedDistance) == reference)
        await settleDelegateHop(until: "the guide listens again") { self.feed.isRunning }
        await move(0, -240)
        #expect(session.record?.lastMatchedAt == clock.now)
    }
}
