//
//  TrailFollowActivityTests+EarlierLaunch.swift
//  OpenHikesTests
//
//  A followed trail's panel that outlived the launch that put it up. Until a
//  matched fix adopts it this process holds no handle to it, so whatever ends
//  the follow or the walk before that has to sweep it, and whatever does not
//  has to leave it for the adoption.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

private struct UnreadableHike: Error {}

extension WidgetFeedSuites.TrailFollowActivityTests {
    /// The tracker of a launch that opens on `hike` again, as its first frame
    /// does, with the panel the launch before put up for it.
    private func relaunchedTracker(following hike: Hike) async -> BackgroundTrailTracker {
        defaults.set(hike.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        presenter.simulatePreviousLaunch(.following(hikeID: hike.id))
        let relaunched = BackgroundTrailTracker(
            container: container,
            defaults: defaults,
            liveActivityController: controller
        )
        relaunched.hikeSelectionChanged(to: hike)
        await settle(relaunched)
        return relaunched
    }

    /// The session of a launch that finds a walk along `hike` last matched
    /// `idle` ago, with its panel still up.
    private func relaunchedSession(
        walking hike: Hike,
        idle: TimeInterval = 3600,
        along revision: String? = nil,
        clock: TestClock = TestClock()
    ) throws -> TrailWalkSession {
        hike.walkInProgress = TrailWalkRecord(
            hikeID: hike.id,
            routeDistanceMeters: hike.distanceMeters,
            startedAt: clock.now.addingTimeInterval(-idle),
            routeRevision: revision ?? TrailWalkRecord.routeRevision(of: hike.route)
        )
        try context.save()
        presenter.simulatePreviousLaunch(.following(hikeID: hike.id))
        return TrailWalkSession(context: context, tracker: tracker, clock: clock.read)
    }

    private func settle(_ tracker: BackgroundTrailTracker) async {
        await tracker.waitForLiveFixPublish()
        await tracker.waitForSelectionPublish()
        await controller.settle()
    }

    // MARK: Taken down

    @Test("choosing another trail, or none, takes an earlier launch's panel down", arguments: [true, false])
    func changingSelectionSweepsTheEarlierPanel(toAnother: Bool) async {
        let tracker = await relaunchedTracker(following: hike())
        #expect(!presenter.shownSubjects.isEmpty)

        tracker.hikeSelectionChanged(to: toAnother ? Fixture.hike(in: context, title: "Second") : nil)
        await settle(tracker)

        #expect(presenter.shownSubjects.isEmpty)
    }

    @Test("turning Follow off takes an earlier launch's panel down")
    func followOffSweepsTheEarlierPanel() async {
        let hike = hike()
        let tracker = await relaunchedTracker(following: hike)
        #expect(!presenter.shownSubjects.isEmpty)

        tracker.endFollowActivity(hikeID: hike.id)
        await settle(tracker)

        #expect(presenter.shownSubjects.isEmpty)
    }

    @Test("ending a walk an earlier launch began takes its panel down")
    func endingTheRestoredWalkSweepsItsPanel() async throws {
        let session = try relaunchedSession(walking: hike())
        session.restoreAtLaunch()

        session.end()
        await settle(tracker)

        #expect(session.walkedHikeID == nil)
        #expect(presenter.shownSubjects.isEmpty)
    }

    @Test("a walk ended because its line was edited takes its panel down")
    func editedLineSweepsTheWalksPanel() async throws {
        let session = try relaunchedSession(walking: hike(), along: "the line before the edit")
        session.restoreAtLaunch()

        await session.lineCheck?.value
        await settle(tracker)

        #expect(session.walkedHikeID == nil, "precondition: the edit ended the walk")
        #expect(presenter.shownSubjects.isEmpty)
    }

    /// Past the launch's own bound the walk is closed without being taken up,
    /// and past the shorter one it is taken up first and then abandoned.
    @Test(
        "a walk found abandoned takes its panel down",
        arguments: [TrailWalkPolicy.staleAtLaunchAfter, TrailWalkPolicy.abandonAfter]
    )
    func abandonedWalkSweepsItsPanel(bound: TimeInterval) async throws {
        let session = try relaunchedSession(walking: hike(), idle: bound + 1)
        session.restoreAtLaunch()

        session.endIfAbandoned()
        await settle(tracker)

        #expect(session.walkedHikeID == nil)
        #expect(presenter.shownSubjects.isEmpty)
    }

    @Test("a walk whose hike was deleted on another device takes its panel down")
    func orphanedWalkSweepsItsPanel() async throws {
        let session = try relaunchedSession(walking: hike())
        session.fetchWalkedHike = { _, _ in nil }

        session.restoreAtLaunch()
        await settle(tracker)

        #expect(presenter.shownSubjects.isEmpty)
    }

    // MARK: Left up

    @Test("a launch that opens on the followed trail again leaves its panel for the next fix")
    func reopeningTheTrailKeepsItsPanel() async throws {
        let hike = hike()
        let panel = HikeActivityAttributes.Subject.following(hikeID: hike.id)
        let tracker = await relaunchedTracker(following: hike)
        #expect(presenter.shownSubjects == [panel])

        let profile = RouteProfile(route: hike.route)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await settle(tracker)

        #expect(presenter.shownSubjects == [panel])
        #expect(presenter.startedSubjects == [panel], "the start that adopts it")
        #expect(presenter.endUnownedKinds.isEmpty)
    }

    @Test("a launch that takes a walk up leaves its panel for the next fix")
    func restoredWalkKeepsItsPanel() async throws {
        let hike = hike()
        let panel = HikeActivityAttributes.Subject.following(hikeID: hike.id)
        let session = try relaunchedSession(walking: hike)
        session.restoreAtLaunch()

        // What the first frame and each return to the front ask.
        tracker.hikeSelectionChanged(to: Fixture.hike(in: context, title: "Compared"))
        session.endIfAbandoned()
        session.checkWalkedLine()
        await session.lineCheck?.value
        await settle(tracker)
        #expect(session.walkedHikeID == hike.id)
        #expect(presenter.shownSubjects == [panel])

        let profile = RouteProfile(route: hike.route)
        session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[1])
        let match = try #require(profile.nearestPoint(to: profile.coordinates[1]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match, walk: session.payload(for: hike.id))
        await settle(tracker)

        #expect(presenter.shownSubjects == [panel])
        #expect(presenter.startedSubjects == [panel], "the start that adopts it")
        #expect(presenter.endUnownedKinds.isEmpty)
    }

    /// The panel is the walk's, whether the launch has taken the walk up or has
    /// yet to read it.
    @Test("turning Follow off on another trail leaves a walk's panel up", arguments: [true, false])
    func followOffElsewhereKeepsTheWalksPanel(walkIsRead: Bool) async throws {
        let hike = hike()
        let session = try relaunchedSession(walking: hike)
        if !walkIsRead { session.fetchWalkedHike = { _, _ in throw UnreadableHike() } }
        session.restoreAtLaunch()
        #expect(session.isWalking(hike.id) == walkIsRead)

        tracker.endFollowActivity(hikeID: Fixture.hike(in: context, title: "Compared").id)
        await settle(tracker)

        #expect(presenter.shownSubjects == [.following(hikeID: hike.id)])
    }
}
