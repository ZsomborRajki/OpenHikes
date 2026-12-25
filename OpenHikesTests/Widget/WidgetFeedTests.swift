//
//  WidgetFeedTests.swift
//  OpenHikesTests
//
//  What the app writes into the App Group for the widget, which computes nothing
//  itself. The live feed's throttle is part of that contract: WidgetKit cuts the
//  reload budget of a widget that asks to be reloaded at every fix.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Testing

@Suite("Feed behavior", .enabled(if: SharedStoreProbe.isAvailable))
final class WidgetFeedTests {
    private let container: ModelContainer
    /// Internal, with the tracker, for the suite's other files.
    let context: ModelContext
    let tracker: BackgroundTrailTracker
    /// The tracker's own suite: `UserDefaults.standard` is the host app's real
    /// preferences.
    private let defaults: UserDefaults

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        tracker = BackgroundTrailTracker(container: container, defaults: defaults)
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    private func hike() -> Hike {
        Fixture.hike(in: context)
    }

    // MARK: Selection

    @Test("selecting a hike publishes everything the widget draws")
    func selectionPublishesSnapshot() async throws {
        let hike = hike()
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == hike.id)
        #expect(snapshot.title == hike.title)
        #expect(snapshot.tintHex == hike.tintHex)
        #expect(snapshot.totalDistanceMeters == hike.distanceMeters)
        #expect(snapshot.liveFix == nil, "a fresh selection has no position yet")

        let first = try #require(snapshot.polyline.first)
        let last = try #require(snapshot.polyline.last)
        #expect(first.latitude.isApproximatelyEqual(to: Fixture.ridgeRoute[0].latitude, absoluteTolerance: 1e-9))
        #expect(last.latitude.isApproximatelyEqual(to: Fixture.ridgeRoute.last?.latitude ?? 0, absoluteTolerance: 1e-9))
        #expect(snapshot.polyline.count == Fixture.ridgeRoute.count)

        #expect(snapshot.elevationLowMeters == 100)
        #expect(snapshot.elevationHighMeters == 260)
    }

    /// The ridge fixture climbs 100→150→220→180→260→240, which is 200 m of ascent
    /// over a 160 m span.
    @Test("the published climb is cumulative, not the height of the summit")
    func selectionPublishesCumulativeClimb() async throws {
        tracker.hikeSelectionChanged(to: hike())
        await tracker.waitForSelectionPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(try #require(snapshot.elevationGainMeters) == 200)
        #expect(try #require(snapshot.elevationLossMeters) == 60)
        #expect(
            snapshot.elevationGainMeters != (snapshot.elevationHighMeters ?? 0) - (snapshot.elevationLowMeters ?? 0),
            "a span would have been the easy wrong answer"
        )
        #expect(snapshot.metrics(limit: 4).map(\.kind) == [.ascent, .length])
    }

    @Test("a route without elevations publishes none")
    func selectionWithoutElevationsPublishesNone() async throws {
        let flat = Fixture.hike(
            in: context,
            title: "Towpath",
            route: Fixture.ridgeRoute.map { point in
                RouteCoordinate(latitude: point.latitude, longitude: point.longitude, timestamp: point.timestamp)
            }
        )
        tracker.hikeSelectionChanged(to: flat)
        await tracker.waitForSelectionPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.elevationGainMeters == nil)
        #expect(snapshot.elevationHighMeters == nil)
        #expect(snapshot.metrics(limit: 4).map(\.kind) == [.length])
    }

    @Test("deselecting clears the trail rather than leaving a stale one")
    func deselectionClears() async {
        tracker.hikeSelectionChanged(to: hike())
        await tracker.waitForSelectionPublish()
        #expect(SharedStore.load() != nil)
        tracker.hikeSelectionChanged(to: nil)
        await tracker.waitForSelectionPublish()
        #expect(SharedStore.load() == nil)
    }

    @Test("a hike with nothing to draw clears the widget")
    func degenerateHikeClears() async {
        tracker.hikeSelectionChanged(to: hike())
        await tracker.waitForSelectionPublish()
        let stub = Fixture.hike(in: context, route: [RouteCoordinate(latitude: 47.63, longitude: 12.86)])
        tracker.hikeSelectionChanged(to: stub)
        await tracker.waitForSelectionPublish()
        #expect(SharedStore.load() == nil)
        // A one-point hike is still a selection, so its publication has to finish
        // too: `publishLiveFix` writes nothing while one is in flight.
        #expect(!tracker.isPublishingSelection)
    }

    @Test("waiting spans a selection that arrives mid-wait")
    func waitSpansASelectionArrivingMidWait() async throws {
        let first = hike()
        let second = Fixture.hike(in: context, title: "Second", route: Fixture.loopRoute)

        tracker.hikeSelectionChanged(to: first)
        // Asked from inside the waiter: from outside, the answer would depend on
        // whether the race below happened on this run.
        let waiter = Task { @MainActor in
            await tracker.waitForSelectionPublish()
            return tracker.isPublishingSelection
        }
        // Not a settle. It lets the waiter reach its suspension before the second
        // selection, which makes that order the likely one, and the assertion
        // holds in either.
        await Task.yield()
        tracker.hikeSelectionChanged(to: second)

        #expect(await waiter.value == false, "the wait resolved on a superseded selection")
        await tracker.waitForSelectionPublish()
        #expect(try #require(SharedStore.load()).hikeID == second.id)
    }

    // MARK: The live fix

    @Test("an on-route fix is published as progress along the trail")
    func liveFixPublished() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        let taken = Date.now.addingTimeInterval(-25)
        tracker.publishLiveFix(hike: hike, profile: profile, match: match, at: taken)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        let fix = try #require(snapshot.liveFix)
        #expect(fix.timestamp == taken, "the widget counts the position's age from it")
        #expect(fix.distanceAlongRouteMeters.isApproximatelyEqual(to: profile.distances[3], absoluteTolerance: 1))
        #expect(fix.offRouteMeters < RouteProfile.followMatchThresholdMeters)

        let fraction = try #require(snapshot.fractionComplete)
        #expect(fraction > 0 && fraction < 1)
        #expect(snapshot.progressFraction == fraction)
        let remaining = try #require(snapshot.remainingDistanceMeters)
        #expect(
            remaining.isApproximatelyEqual(to: hike.distanceMeters - fix.distanceAlongRouteMeters, absoluteTolerance: 1)
        )
    }

    /// A fix carries the line the screen read, because reading the hike's own would
    /// decode it on the main actor. The one handed in is another trail's, and the
    /// store is cleared first, because a stored trail keeps the line it has.
    @Test("a live fix from the hike's screen is published with the screen's line")
    func liveFixCarriesTheScreensLine() async throws {
        let hike = hike()
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        SharedStore.clear()
        let line = Fixture.loopRoute
        let profile = RouteProfile(route: line)

        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        let shown = SelectedLine.Line(route: line, distanceMeters: profile.totalDistanceMeters)
        tracker.publishLiveFix(hike: hike, profile: profile, match: match, line: shown)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.liveFix != nil)
        let first = try #require(snapshot.polyline.first)
        #expect(
            first.latitude.isApproximatelyEqual(to: line.first?.latitude ?? 0, absoluteTolerance: 1e-9),
            "the screen's line, not the hike's"
        )
        #expect(snapshot.totalDistanceMeters == profile.totalDistanceMeters)
    }

    /// The trail's height, not the receiver's altitude, which is the noisiest
    /// figure a phone reports.
    @Test("an on-route fix carries the trail's height at that point")
    func liveFixCarriesItsElevation() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        let elevation = try #require(snapshot.liveFix?.elevationMeters)
        #expect(elevation.isApproximatelyEqual(to: Fixture.ridgeRoute[3].elevation ?? 0, absoluteTolerance: 1))
        #expect(snapshot.metrics(limit: 3).map(\.kind) == [.ascent, .length, .currentElevation])
    }

    @Test("a live fix during a walk publishes its coverage")
    func liveFixDuringAWalkPublishesCoverage() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        let session = TrailWalkSession(context: context, tracker: tracker)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        for index in 0...2 {
            session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[index])
        }

        let match = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: match, walk: session.payload(for: hike.id))
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        let walk = try #require(snapshot.walk)
        #expect(walk.state == .active)
        #expect(walk.coveredFraction == session.coveredFraction)
        let reached = profile.distances[2] / profile.totalDistanceMeters
        #expect(walk.coveredFraction.isApproximatelyEqual(to: reached, absoluteTolerance: 0.001))
        #expect(snapshot.progressFraction == walk.coveredFraction)
    }

    @Test("a fix off the trail publishes no position")
    func offRouteFixPublishesNothing() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let far = try #require(
            profile.nearestPoint(to: CLLocationCoordinate2D(latitude: 37.3350, longitude: -122.0200))
        )
        #expect(far.offRouteMeters > RouteProfile.followMatchThresholdMeters, "precondition: this fix is off the trail")
        tracker.publishLiveFix(hike: hike, profile: profile, match: far)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.liveFix == nil)
        #expect(snapshot.fractionComplete == nil)
        #expect(snapshot.progressFraction == nil)
    }

    @Test("a second fix moments later doesn't republish")
    func publishesAreThrottled() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let first = try #require(profile.nearestPoint(to: profile.coordinates[1]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: first)
        await tracker.waitForLiveFixPublish()
        let published = try #require(SharedStore.load()?.liveFix)

        let later = try #require(profile.nearestPoint(to: profile.coordinates[4]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: later)
        await tracker.waitForLiveFixPublish()
        let stillPublished = try #require(SharedStore.load()?.liveFix)
        #expect(stillPublished.distanceAlongRouteMeters == published.distanceAlongRouteMeters)
    }

    @Test("losing the trail is published immediately, throttle or not")
    func statusFlipBypassesTheThrottle() async throws {
        let hike = hike()
        let profile = RouteProfile(route: hike.route)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let onRoute = try #require(profile.nearestPoint(to: profile.coordinates[1]))
        tracker.publishLiveFix(hike: hike, profile: profile, match: onRoute)
        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix != nil)

        tracker.publishLiveFix(hike: hike, profile: profile, match: nil)
        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix == nil, "walking off the trail should show right away")
    }

    /// The screen of a hike that is not the selected one can still be publishing.
    @Test("a fix for a hike that isn't the tracked one is ignored")
    func ignoresUntrackedHikes() async throws {
        let tracked = hike()
        let other = Fixture.hike(in: context, title: "Elsewhere")
        tracker.hikeSelectionChanged(to: tracked)
        await tracker.waitForSelectionPublish()

        let profile = RouteProfile(route: other.route)
        let match = try #require(profile.nearestPoint(to: profile.coordinates[2]))
        tracker.publishLiveFix(hike: other, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == tracked.id)
        #expect(snapshot.liveFix == nil)
    }

    @Test("switching trails starts the new one from scratch")
    func switchingTrailsResets() async throws {
        let first = hike()
        let profile = RouteProfile(route: first.route)
        tracker.hikeSelectionChanged(to: first)
        await tracker.waitForSelectionPublish()
        let match = try #require(profile.nearestPoint(to: profile.coordinates[3]))
        tracker.publishLiveFix(hike: first, profile: profile, match: match)
        await tracker.waitForLiveFixPublish()
        #expect(SharedStore.load()?.liveFix != nil)

        let second = Fixture.hike(in: context, title: "Second")
        tracker.hikeSelectionChanged(to: second)
        await tracker.waitForSelectionPublish()
        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == second.id)
        #expect(snapshot.liveFix == nil)
    }

    @Test("rapid selection changes publish only the latest trail")
    func rapidSelectionPublishesLatest() async throws {
        let first = hike()
        let second = Fixture.hike(in: context, title: "Second", route: Fixture.loopRoute)

        tracker.hikeSelectionChanged(to: first)
        tracker.hikeSelectionChanged(to: second)
        await tracker.waitForSelectionPublish()

        #expect(try #require(SharedStore.load()).hikeID == second.id)
    }

    @Test("deselecting while a publish is pending can't restore a stale trail")
    func pendingPublishCannotOutliveDeselection() async {
        tracker.hikeSelectionChanged(to: hike())
        tracker.hikeSelectionChanged(to: nil)
        await tracker.waitForSelectionPublish()

        #expect(SharedStore.load() == nil)
    }
}
