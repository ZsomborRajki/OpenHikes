//
//  BackgroundDeliveryTests+WalkEnds.swift
//  OpenHikesTests
//
//  What the widget and the fixes go back to when a walk that a launch took up
//  ends. A launch has the selection as an id alone, and one the system made
//  has no screen to select it again.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

private struct UnreadableHike: Error {}

extension BackgroundDeliveryTests {
    /// A launch that finds a walk along `walked` open, after one fix on it: the
    /// widget holds its trail. Background tracking is on, and `region` still
    /// has what an earlier launch registered.
    private func relaunch(
        walking walked: Hike,
        region: FakeTrailRegionMonitor = FakeTrailRegionMonitor()
    ) async throws -> (tracker: BackgroundTrailTracker, session: TrailWalkSession) {
        walked.walkInProgress = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: walked.distanceMeters,
            startedAt: .now
        )
        try fixture.context.save()
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        fixture.monitor.authorization = .always
        await region.setRegion(TrailRegion(route: Fixture.ridgeRoute.map(\.clCoordinate)))

        let tracker = fixture.launch(regionMonitor: region)
        let session = TrailWalkSession(context: fixture.context, tracker: tracker)
        session.restoreAtLaunch()
        await deliver(fix(at: try #require(walked.route.dropFirst().first).clCoordinate))
        try #require(tracker.trackedHikeID == walked.id)
        try #require(SharedStore.load()?.hikeID == walked.id)
        return (tracker, session)
    }

    /// Everything a walk's end sets going, in its order.
    private func settle(_ tracker: BackgroundTrailTracker) async {
        await tracker.waitForLiveFixPublish()
        await tracker.waitForSelectionPublish()
    }

    @Test("a walk taken up at launch gives everything back to the selection as it ends", arguments: [true, false])
    func walkEndReturnsToTheSelection(hasSelection: Bool) async throws {
        let selected = hasSelection ? try fixture.selectHike(route: Fixture.loopRoute) : nil
        let region = FakeTrailRegionMonitor()
        let (tracker, session) = try await relaunch(walking: try fixture.saveHike(), region: region)

        session.end()
        await settle(tracker)

        #expect(tracker.trackedHikeID == selected?.id)
        #expect(SharedStore.load()?.hikeID == selected?.id)
        #expect(fixture.monitor.isMonitoring == hasSelection, "nothing selected, nothing for a wake-up to do")
        #expect(await region.registeredRegion == selected.flatMap { hike in
            TrailRegion(route: hike.route.map(\.clCoordinate))
        })
    }

    /// Published again, it would lose its fix and spend a reload.
    @Test("a walk on the selected hike leaves its trail on the widget as it is")
    func walkOnTheSelectionPublishesNothing() async throws {
        let selected = try fixture.selectHike()
        let (tracker, session) = try await relaunch(walking: selected)

        session.end()
        await settle(tracker)

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == selected.id)
        #expect(snapshot.walk == nil)
        #expect(snapshot.liveFix != nil)
    }

    /// The second start finds the first walk's trail tracked, which is only
    /// sometimes the selection.
    @Test("two walks back to back give the widget back to the selection", arguments: [true, false])
    func backToBackWalksReturnToTheSelection(firstIsOnTheSelection: Bool) async throws {
        let selected = try fixture.selectHike(route: Fixture.loopRoute)
        let first = firstIsOnTheSelection ? selected : try fixture.saveHike()
        let (tracker, session) = try await relaunch(walking: first)

        session.end()
        tracker.walkDidStart(hikeID: try fixture.saveHike().id)
        await settle(tracker)
        #expect(SharedStore.load()?.liveFix != nil, "the selection waits for the second walk too")
        tracker.walkDidEnd(final: nil)
        await settle(tracker)

        #expect(tracker.trackedHikeID == selected.id)
        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == selected.id)
        #expect(snapshot.liveFix == nil, "published as a new selection")
    }

    enum Unadopted: CaseIterable, Sendable { case hikeGone, stale }

    /// The widget still has the walk from the launch that ran it.
    @Test(
        "a walk the next launch does not take up leaves the widget to the selection",
        arguments: Unadopted.allCases, [true, false]
    )
    func unadoptedWalkLeavesTheWidget(found: Unadopted, hasSelection: Bool) async throws {
        let selected = hasSelection ? try fixture.selectHike(route: Fixture.loopRoute) : nil
        let walked = try fixture.saveHike()
        _ = try await relaunch(walking: walked)
        if found == .stale {
            walked.walkInProgress = TrailWalkRecord(
                hikeID: walked.id,
                routeDistanceMeters: walked.distanceMeters,
                startedAt: Date(timeIntervalSinceNow: -TrailWalkPolicy.staleAtLaunchAfter - 60)
            )
            try fixture.context.save()
        }

        let region = FakeTrailRegionMonitor()
        let tracker = fixture.launch(regionMonitor: region)
        let session = TrailWalkSession(context: fixture.context, tracker: tracker)
        if found == .hikeGone { session.fetchWalkedHike = { _, _ in nil } }
        session.restoreAtLaunch()
        await settle(tracker)

        #expect((walked.walkInProgress == nil) == (found == .stale), "precondition: closed, or kept for its hike")
        #expect(SharedStore.load()?.hikeID == selected?.id)
        #expect(SharedStore.load()?.walk == nil)
    }

    /// Its hike can stay away for weeks, and a publication spends a widget
    /// reload.
    @Test("a walk passed over again publishes nothing")
    func passedOverAgainPublishesNothing() async throws {
        let selected = try fixture.selectHike(route: Fixture.loopRoute)
        let missing = try fixture.saveHike()
        _ = try await relaunch(walking: missing)
        let start = try #require(missing.walkInProgress?.startedAt)
        await launchWithoutTheHike()
        try #require(missing.walkInProgress?.startedAt == start)
        await deliver(fix(at: Fixture.loopRoute[1].clCoordinate))
        try #require(SharedStore.load()?.hikeID == selected.id)
        try #require(SharedStore.load()?.liveFix != nil)

        let reloads = WidgetReloadSpy()
        await launchWithoutTheHike(widgetReload: reloads.reload)

        #expect(missing.walkInProgress?.startedAt == start)
        #expect(reloads.count == 0)
        #expect(SharedStore.load()?.liveFix != nil, "a publication would have dropped it")
    }

    private func launchWithoutTheHike(widgetReload: TrailWidgetReload = .system) async {
        let tracker = fixture.launch(widgetReload: widgetReload)
        let session = TrailWalkSession(context: fixture.context, tracker: tracker)
        session.fetchWalkedHike = { _, _ in nil }
        session.restoreAtLaunch()
        await settle(tracker)
    }

    @Test("a walk passed over for an older one leaves the widget too")
    func olderWalkIsTakenUpInstead() async throws {
        let older = try fixture.saveHike(route: Fixture.loopRoute)
        let missingID = try fixture.saveHike().id
        _ = try await relaunch(walking: try Fixture.hike(missingID, in: fixture.context))
        try #require(SharedStore.load()?.walk != nil)
        var paused = TrailWalkRecord(
            hikeID: older.id,
            routeDistanceMeters: older.distanceMeters,
            startedAt: Date(timeIntervalSinceNow: -3600)
        )
        paused.pause(at: .now)
        older.walkInProgress = paused
        try fixture.context.save()

        let tracker = fixture.launch()
        let session = TrailWalkSession(context: fixture.context, tracker: tracker)
        session.fetchWalkedHike = { context, id in
            id == missingID ? nil : try TrailWalkSession.fetchHike(in: context, id: id)
        }
        session.restoreAtLaunch()
        await settle(tracker)

        #expect(session.walkedHikeID == older.id)
        #expect(tracker.trackedHikeID == older.id)
        #expect(SharedStore.load()?.hikeID == older.id)
        #expect(SharedStore.load()?.walk?.state == .paused)
    }

    /// A fix on the selected trail can be what has the walk read again.
    @Test("a fix that takes up an unread walk is not published over its trail")
    func theFixThatTakesUpAWalkIsNotPublished() async throws {
        try fixture.selectHike(route: Fixture.loopRoute)
        let walked = try fixture.saveHike()
        _ = try await relaunch(walking: walked)
        let tracker = fixture.launch()
        let session = TrailWalkSession(context: fixture.context, tracker: tracker)
        let readable = session.fetchWalkedHike
        session.fetchWalkedHike = { _, _ in throw UnreadableHike() }
        session.restoreAtLaunch()
        try #require(session.owesLaunchRestore)
        session.fetchWalkedHike = readable

        await deliver(fix(at: Fixture.loopRoute[1].clCoordinate))

        #expect(session.walkedHikeID == walked.id, "precondition: taken up")
        #expect(SharedStore.load()?.hikeID == walked.id)
    }

    @Test("a selected hike deleted during the walk reads as no selection")
    func deletedSelectionReadsAsNone() async throws {
        let selected = try fixture.selectHike(route: Fixture.loopRoute)
        let (tracker, session) = try await relaunch(walking: try fixture.saveHike())
        fixture.context.delete(selected)
        try fixture.context.save()

        session.end()
        await settle(tracker)

        #expect(tracker.trackedHikeID == nil)
        #expect(SharedStore.load() == nil)
        #expect(!fixture.monitor.isMonitoring)
    }

    @Test("a selection that cannot be read as the walk ends is kept, and drawn with the next fix")
    func unreadableSelectionIsKept() async throws {
        let selected = try fixture.selectHike(route: Fixture.loopRoute)
        let region = FakeTrailRegionMonitor()
        let (tracker, session) = try await relaunch(walking: try fixture.saveHike(), region: region)
        tracker.fetchSelectedHike = { _, _ in throw UnreadableHike() }

        session.end()
        await settle(tracker)
        await tracker.waitForTrailRegionWatch()
        #expect(tracker.trackedHikeID == selected.id)
        #expect(SharedStore.load() != nil, "unread is not deselected")
        #expect(fixture.monitor.isMonitoring)
        #expect(await region.registeredRegion == nil, "another trail's would stand monitoring down for this one")

        await deliver(fix(at: Fixture.loopRoute[1].clCoordinate))
        #expect(SharedStore.load()?.hikeID == selected.id)
    }
}
