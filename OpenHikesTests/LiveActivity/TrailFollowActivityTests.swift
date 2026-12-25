//
//  TrailFollowActivityTests.swift
//  OpenHikesTests
//
//  That following a trail reaches the Lock Screen, and leaves it: how
//  ``BackgroundTrailTracker`` is wired to the policy
//  `HikeLiveActivityControllerTests` holds.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Synchronization
import Testing
import UIKit

@Suite("Trail follow Live Activity", .enabled(if: SharedStoreProbe.isAvailable))
final class TrailFollowActivityTests {
    let container: ModelContainer
    let context: ModelContext
    let tracker: BackgroundTrailTracker
    let controller: HikeLiveActivityController
    let presenter: StubHikeActivityPresenter
    let defaults: UserDefaults
    private let lifecycleCenter = NotificationCenter()

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        defaults.set(true, forKey: SettingsSwitch.liveActivities.key)
        presenter = StubHikeActivityPresenter()
        controller = HikeLiveActivityController(
            presenter: presenter,
            defaults: defaults,
            lifecycleCenter: lifecycleCenter
        )
        tracker = BackgroundTrailTracker(
            container: container,
            defaults: defaults,
            liveActivityController: controller
        )
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    func hike() -> Hike {
        Fixture.hike(in: context)
    }

    @Test("passing over a missing walk leaves a different trail’s panel alone")
    func missingHikeKeepsOtherPanel() async throws {
        let missing = hike()
        try context.save()
        tracker.hikeSelectionChanged(to: missing)
        await tracker.waitForSelectionPublish()
        try #require(SharedStore.load()?.hikeID == missing.id)
        let other = HikeActivityAttributes.Subject.following(hikeID: UUID())
        presenter.simulatePreviousLaunch(other)
        let session = TrailWalkSession(context: context, tracker: tracker)
        session.takeDownWalk(ofMissingHike: missing.id)
        await tracker.waitForLiveFixPublish()
        await tracker.waitForSelectionPublish()
        await controller.settle()
        #expect(presenter.shownSubjects == [other])
    }

    @Test("selecting a trail alone starts no activity")
    func selectionAloneStartsNothing() async {
        tracker.hikeSelectionChanged(to: hike())
        await tracker.waitForSelectionPublish()
        #expect(presenter.calls.isEmpty)
        #expect(controller.activeSubject == nil)
    }

    @Test("a matched fix puts the trail on the Lock Screen")
    func matchedFixStartsAnActivity() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()

        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)])
        let state = try #require(presenter.startedStates.first)
        #expect(state.distanceMeters.isApproximatelyEqual(to: profile.distances[3], absoluteTolerance: 1))
        #expect(state.offRouteMeters != nil)
    }

    @Test("the activity and the widget read the same snapshot")
    func activityMatchesTheStoredSnapshot() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()

        let snapshot = try #require(SharedStore.load())
        let stored = HikeActivityAttributes.ContentState(following: snapshot)
        #expect(presenter.startedStates.first == stored)
    }

    @Test("changing the selection takes the activity down")
    func changingSelectionEndsTheActivity() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        #expect(controller.activeSubject != nil)

        let other = Fixture.hike(in: context, title: "Second", route: Fixture.loopRoute)
        tracker.hikeSelectionChanged(to: other)
        await tracker.waitForSelectionPublish()
        await controller.settle()
        #expect(controller.activeSubject == nil)
        #expect(presenter.endCount == 1)
    }

    @Test("clearing the selection takes the activity down")
    func clearingSelectionEndsTheActivity() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()

        tracker.hikeSelectionChanged(to: nil)
        await tracker.waitForSelectionPublish()
        await controller.settle()
        #expect(controller.activeSubject == nil)
    }

    /// The deselection comes a pass later, and finds no trail tracked.
    @Test("deleting the followed hike takes the activity down")
    func deletionEndsTheActivity() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        try #require(controller.activeSubject != nil)

        tracker.letGo(ofDeletedHike: hike.id)
        tracker.hikeSelectionChanged(to: nil)
        await tracker.waitForSelectionPublish()
        await controller.settle()
        #expect(controller.activeSubject == nil)
    }

    /// The fix is past its write, waiting for the widget to be redrawn.
    @Test("a fix under way as its hike is deleted does not start one")
    func fixUnderWayStartsNothing() async throws {
        let hike = hike()
        let isHeld = Mutex(false)
        let isArmed = Mutex(false)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let feed = BackgroundTrailTracker(
            container: container,
            defaults: defaults,
            liveActivityController: controller,
            widgetReload: TrailWidgetReload {
                let holds = isArmed.withLock { isArmed in
                    defer { isArmed = false }
                    return isArmed
                }
                guard holds else { return }
                isHeld.withLock { $0 = true }
                release.wait()
            }
        )
        feed.hikeSelectionChanged(to: hike)
        await feed.waitForSelectionPublish()
        isArmed.withLock { $0 = true }
        let profile = RouteProfile(route: hike.route)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        feed.publishLiveFix(hike: hike, profile: profile, match: match)
        await settleDelegateHop(until: "the fix is written") { isHeld.withLock(\.self) }

        feed.letGo(ofDeletedHike: hike.id)
        release.signal()
        await feed.waitForLiveFixPublish()
        await controller.settle()
        #expect(presenter.startedSubjects.isEmpty)
    }

    /// Turning auto-follow off stops the foreground feed, and a panel that goes
    /// stale is not taken down for it.
    @Test("ending the follow explicitly takes the activity down")
    func endingTheFollowRemovesTheActivity() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()

        tracker.endFollowActivity(hikeID: hike.id)
        await controller.settle()
        #expect(controller.activeSubject == nil)
        #expect(
            presenter.calls.last == .end(finalState: nil, dismissAfter: nil)
        )
    }

    @Test("a refused follow that has ended is not offered again", arguments: [true, false])
    func endedRefusedFollowIsNotOffered(byDeselecting: Bool) async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        presenter.refusesStarts = 1
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        await controller.settle()
        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)])
        #expect(controller.activeSubject == nil, "precondition: the system refused it")

        if byDeselecting {
            tracker.hikeSelectionChanged(to: nil)
            await tracker.waitForSelectionPublish()
        } else {
            tracker.endFollowActivity(hikeID: hike.id)
        }
        lifecycleCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await controller.settle()

        #expect(presenter.startedSubjects == [.following(hikeID: hike.id)])
        #expect(controller.activeSubject == nil)
    }

    @Test("ending the follow leaves a recording's activity alone")
    func endingTheFollowSparesARecording() async {
        let sessionID = UUID()
        controller.update(
            HikeActivityRequest(
                attributes: .recording(
                    sessionID: sessionID,
                    title: "Morning walk",
                    tintHex: Hike.defaultTintHex
                ),
                state: .init(distanceMeters: 100)
            )
        )
        await controller.settle()
        #expect(controller.activeSubject == .recording(sessionID: sessionID))

        tracker.endFollowActivity(hikeID: nil)
        await controller.settle()
        #expect(controller.activeSubject == .recording(sessionID: sessionID))
        #expect(presenter.endCount == 0)
    }

    @Test("a tracker with no controller publishes normally")
    func trackerWithoutAControllerIsUnaffected() async throws {
        let plain = BackgroundTrailTracker(
            container: container,
            defaults: Scratch.defaults()
        )
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        plain.hikeSelectionChanged(to: hike)
        await plain.waitForSelectionPublish()
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        plain.publishLiveFix(hike: hike, profile: profile, match: match)
        await plain.waitForLiveFixPublish()

        #expect(SharedStore.load()?.liveFix != nil)
        #expect(presenter.calls.isEmpty)
    }
}
