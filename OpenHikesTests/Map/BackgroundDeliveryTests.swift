//
//  BackgroundDeliveryTests.swift
//  OpenHikesTests
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import SwiftData
import Testing

extension WidgetFeedSuites {
/// Serialized with the other widget feed suites, because all of them write the
/// one App Group payload.
@Suite("Background delivery", .serialized)
final class BackgroundDeliveryTests {
    private let container: ModelContainer
    private let context: ModelContext
    let defaults: UserDefaults
    private let monitor = StubLocationMonitor()
    /// Held for the length of the test: the monitor holds its delegate weakly,
    /// as CoreLocation does.
    private var retainedTracker: BackgroundTrailTracker?

    init() throws {
        container = try Fixture.modelContainer()
        context = ModelContext(container)
        defaults = Scratch.defaults()
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    /// A hike in the store and recorded as the last selection, which is all a
    /// relaunched process has.
    func selectedHike(route: [RouteCoordinate] = Fixture.ridgeRoute) -> Hike {
        let hike = Fixture.hike(in: context, route: route)
        try? context.save()
        defaults.set(hike.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        return hike
    }

    /// A tracker as a background relaunch builds one: no selection call and no
    /// published snapshot.
    @discardableResult func relaunchedTracker() -> BackgroundTrailTracker {
        let newTracker = BackgroundTrailTracker(container: container, monitor: monitor, defaults: defaults)
        retainedTracker = newTracker
        return newTracker
    }

    func fix(
        at coordinate: CLLocationCoordinate2D,
        accuracy: CLLocationAccuracy = 10,
        age: TimeInterval = 0,
        course: CLLocationDirection = -1,
        speed: CLLocationSpeed = -1
    ) -> CLLocation {
        CLLocation(
            coordinate: coordinate,
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: -1,
            course: course,
            speed: speed,
            timestamp: Date().addingTimeInterval(-age)
        )
    }

    /// Hands a fix to the delegate and waits for the publication it starts,
    /// because matching and the snapshot's write are both off the main actor.
    /// A fix the tracker refuses starts nothing and the wait returns at once,
    /// so this is safe before a negative assertion too.
    func deliver(_ location: CLLocation) async {
        monitor.deliver(location)
        await retainedTracker?.waitForLiveFixPublish()
    }

    @Test("a fix delivered after a relaunch extends the walk left open, not the selection")
    func backgroundFixExtendsTheOpenWalk() async throws {
        let walked = Fixture.hike(in: context, title: "Walked", route: Fixture.ridgeRoute)
        let profile = RouteProfile(route: walked.route)
        var record = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: profile.totalDistanceMeters,
            startedAt: .now
        )
        record.coverage.record(distance: profile.distances[0])
        record.coverage.record(distance: profile.distances[1])
        walked.walkInProgress = record
        try context.save()
        // The selection moved on to another trail before the kill.
        let compared = selectedHike(route: Fixture.loopRoute)
        let tracker = relaunchedTracker()
        let session = TrailWalkSession(context: context, tracker: tracker)
        session.restoreAtLaunch()
        #expect(tracker.trackedHikeID == walked.id, "the walk's hike, not \(compared.title)")
        let before = session.coveredFraction

        await deliver(fix(at: profile.coordinates[2]))

        #expect(session.coveredFraction > before)
        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == walked.id)
        #expect(snapshot.walk?.coveredFraction == session.coveredFraction)
    }

    /// Ninety meters back on fixes good to 60 m is a hiker who may not have
    /// moved; 130 m is a turn.
    @Test("a background fix is weighed by its accuracy before it turns the walk")
    func backgroundFixIsWeighedBeforeATurn() async throws {
        let walked = Fixture.hike(in: context, title: "Walked", route: Fixture.ridgeRoute)
        let profile = RouteProfile(route: walked.route)
        var record = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: profile.totalDistanceMeters,
            startedAt: .now
        )
        record.coverage.record(distance: profile.distances[0], accuracy: 60)
        record.coverage.record(distance: profile.distances[2], accuracy: 60)
        walked.walkInProgress = record
        try context.save()
        defaults.set(walked.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        let session = TrailWalkSession(context: context, tracker: relaunchedTracker())
        session.restoreAtLaunch()
        try #require(session.record?.coverage.direction == .towardsEnd)
        let reached = profile.distances[2]

        await deliver(fix(at: try #require(profile.coordinate(atDistance: reached - 90)), accuracy: 60))
        let matched = try #require(session.record?.coverage.lastMatchedDistance)
        #expect(matched.isApproximatelyEqual(to: reached - 90, absoluteTolerance: 1), "matched at \(matched)")
        #expect(session.record?.coverage.direction == .towardsEnd)

        await deliver(fix(at: try #require(profile.coordinate(atDistance: reached - 130)), accuracy: 60))
        #expect(session.record?.coverage.direction == .towardsStart)
    }

    /// Off the trail every significant change is unmatched, so the six-hour
    /// rule has to run on those too, or the widget and the Lock Screen keep
    /// the walk until the app is opened.
    @Test("an off-route background fix still closes a walk abandoned six hours ago")
    func offRouteBackgroundFixClosesAnAbandonedWalk() async throws {
        let walked = Fixture.hike(in: context, title: "Walked", route: Fixture.ridgeRoute)
        let profile = RouteProfile(route: walked.route)
        var record = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: profile.totalDistanceMeters,
            startedAt: Date(timeIntervalSinceNow: -TrailWalkPolicy.abandonAfter - 7200)
        )
        record.coverage.record(distance: profile.distances[0])
        record.coverage.record(distance: profile.distances[1])
        record.lastMatchedAt = Date(timeIntervalSinceNow: -TrailWalkPolicy.abandonAfter - 60)
        walked.walkInProgress = record
        try context.save()
        defaults.set(walked.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        let tracker = relaunchedTracker()
        let session = TrailWalkSession(context: context, tracker: tracker)
        session.restoreAtLaunch()
        #expect(session.walkedHikeID == walked.id, "precondition: adopted, since it is not stale enough to close")

        // About 900 m west of the ridge: accepted, and matched against
        // nothing.
        await deliver(fix(at: CLLocationCoordinate2D(latitude: 37.3340, longitude: -122.0400)))

        #expect(session.walkedHikeID == nil, "an unmatched fix is still a fix the rule can be asked about")
        #expect(walked.walkInProgress == nil)
    }

    @Test("a fix delivered after a relaunch is matched against the persisted selection")
    func backgroundFixPublishesProgress() async throws {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        relaunchedTracker()

        await deliver(fix(at: profile.coordinates[3]))

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.hikeID == hike.id, "the selection came from defaults, not from memory")
        let live = try #require(snapshot.liveFix)
        #expect(live.distanceAlongRouteMeters.isApproximatelyEqual(to: profile.distances[3], absoluteTolerance: 1))
    }

    @Test("a fix off the trail clears the published position")
    func offRouteFixClearsTheLiveFix() async throws {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        relaunchedTracker()

        await deliver(fix(at: profile.coordinates[2]))
        #expect(try #require(SharedStore.load()).liveFix != nil, "precondition: on the trail first")

        // About 900 m west of the ridge, well past the follow threshold.
        await deliver(fix(at: CLLocationCoordinate2D(latitude: 37.3340, longitude: -122.0400)))

        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.liveFix == nil, "a hiker who left the trail has no progress along it")
        #expect(snapshot.hikeID == hike.id, "but the trail itself is still what's shown")
    }

    /// Significant-change delivery hands over cached fixes on a relaunch, and
    /// one older than ``LocationFixPolicy/backgroundMaximumAge`` is a place
    /// the hiker has left.
    @Test("a stale fix is refused")
    func staleFixIsRefused() async {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        relaunchedTracker()

        await deliver(fix(at: profile.coordinates[3], age: LocationFixPolicy.backgroundMaximumAge + 60))

        #expect(SharedStore.load() == nil, "nothing should have been published at all")
    }

    /// A fix less certain than the matching tolerance cannot say whether the
    /// hiker is on the trail at all.
    @Test("a fix too imprecise to match is refused")
    func impreciseFixIsRefused() async {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        relaunchedTracker()

        await deliver(
            fix(at: profile.coordinates[3], accuracy: RouteProfile.followMatchThresholdMeters + 100)
        )

        #expect(SharedStore.load() == nil)
    }

    @Test("a fix for a hike that has been deleted publishes nothing")
    func deletedHikePublishesNothing() async throws {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        relaunchedTracker()
        context.delete(hike)
        try context.save()

        await deliver(fix(at: profile.coordinates[3]))

        #expect(SharedStore.load() == nil, "there is no trail to report progress along")
    }

    @Test("a fix with no persisted selection publishes nothing")
    func noSelectionPublishesNothing() async {
        _ = Fixture.hike(in: context)
        relaunchedTracker()

        await deliver(fix(at: Fixture.ridgeRoute[3].clCoordinate))

        #expect(SharedStore.load() == nil)
    }

    @Test("matching continues from the distance the previous launch persisted")
    func matchingResumesFromPersistedDistance() async throws {
        // At the trailhead the outbound and return legs are less than a meter
        // apart, so only the persisted distance can say which one the hiker is
        // on.
        let hike = selectedHike(route: Fixture.outAndBackRoute)
        let profile = RouteProfile(route: hike.route)
        let total = try #require(profile.distances.last)
        relaunchedTracker()

        let trailhead = profile.coordinates[0]
        await deliver(fix(at: trailhead))
        let cold = try #require(SharedStore.load()?.liveFix)
        #expect(cold.distanceAlongRouteMeters < total / 2, "with nothing to go on, a fix here is the start")

        // Relaunched knowing the hiker was nearly home. Matching reads this
        // off the main actor, so it is written only once the previous fix has
        // been waited for.
        defaults.set(total, forKey: SettingsKey.lastMatchedDistance)
        await deliver(fix(at: trailhead))

        let resumed = try #require(SharedStore.load()?.liveFix)
        #expect(
            resumed.distanceAlongRouteMeters > total / 2,
            "a hiker finishing an out-and-back must not be reported as just starting it"
        )
    }

    @Test("a matched background fix persists its distance for the next launch")
    func matchedFixPersistsItsDistance() async throws {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        relaunchedTracker()

        await deliver(fix(at: profile.coordinates[3]))

        let persisted = defaults.object(forKey: SettingsKey.lastMatchedDistance) as? Double
        #expect((try #require(persisted)).isApproximatelyEqual(to: profile.distances[3], absoluteTolerance: 1))
    }

    /// Fixes hundreds of meters apart on legs under a meter apart: continuity
    /// alone would put every fix on the way home onto the way out, and
    /// coverage would stall near half. Only the course tells the legs apart,
    /// on the first fix past the turn too.
    @Test("a sparse background walk home along an out-and-back reaches the end")
    func sparseBackgroundWalkHomeReachesTheEnd() async throws {
        let walked = Fixture.hike(in: context, title: "Out and back", route: Fixture.outAndBackRoute)
        let profile = RouteProfile(route: walked.route)
        var record = TrailWalkRecord(
            hikeID: walked.id,
            routeDistanceMeters: profile.totalDistanceMeters,
            startedAt: .now
        )
        record.coverage.record(distance: profile.distances[0])
        walked.walkInProgress = record
        try context.save()
        defaults.set(walked.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        let tracker = relaunchedTracker()
        let session = TrailWalkSession(context: context, tracker: tracker)
        session.restoreAtLaunch()
        #expect(tracker.trackedHikeID == walked.id)
        // A fix every third vertex, about 170 m apart: inside the gap a walk's
        // coverage bridges, so the walk can only fail to end by matching the
        // wrong leg. The fixture turns at its middle vertex.
        let turn = profile.coordinates.count / 2
        let home = profile.coordinates.count - 1

        for index in stride(from: 0, to: turn, by: 3) {
            await deliver(fix(at: profile.coordinates[index], course: 0, speed: 1.2))
        }
        #expect(session.walkedHikeID == walked.id, "halfway, and still walking")
        for index in Array(stride(from: turn + 1, to: home, by: 3)) + [home] {
            await deliver(fix(at: profile.coordinates[index], course: 180, speed: 1.2))
        }

        let ended = try #require(session.lastEndedWalk, "coverage stalled at \(session.coveredFraction)")
        #expect(ended.endReason == .reachedEnd)
        #expect(session.walkedHikeID == nil)
    }

    // MARK: The boundary an End leaves behind

    /// Walks `hike` far enough to be worth keeping and then ends it, which
    /// holds the trail closed until the hiker leaves its route.
    private func endedWalk(on hike: Hike, profile: RouteProfile, session: TrailWalkSession) {
        for index in 0...2 {
            session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[index])
        }
        session.end()
    }

    /// The session is not told that another device edited the line. The feed's
    /// own read of it, to match the fix, is what finds out.
    @Test("a background fix ends a walk along a line saved elsewhere, from the read it matched against")
    func backgroundFixEndsAWalkAlongALineSavedElsewhere() async throws {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        let tracker = relaunchedTracker()
        let session = TrailWalkSession(context: context, tracker: tracker)
        for index in 0...2 {
            session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[index])
        }
        try context.save()
        let original = hike.route

        try await SelectedLineStoreWatchTests.saveElsewhere(hike.id, in: container) { stored in
            stored.replaceRoute(with: Array(stored.route.dropLast()))
        }
        try #require(hike.route == original, "the premise: this context was not told")
        await deliver(fix(at: profile.coordinates[3]))

        #expect(session.walkedHikeID == nil)
        #expect(session.lastEndedWalk?.endReason == .routeChanged)
    }

    /// With the phone locked, only the background feed sees the hiker leave
    /// the route. Unheard, it would leave the next match refused.
    @Test("an off-route background fix rearms a hike whose walk was ended")
    func offRouteBackgroundFixRearmsAnEndedWalk() async {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        let tracker = relaunchedTracker()
        let session = TrailWalkSession(context: context, tracker: tracker)
        endedWalk(on: hike, profile: profile, session: session)
        #expect(!session.canStart(hike), "precondition: End holds the trail closed")

        // The walk away, seen by the background feed alone: about 900 m west
        // of the ridge, well past the follow threshold.
        await deliver(fix(at: CLLocationCoordinate2D(latitude: 37.3340, longitude: -122.0400)))

        // Back on the trail with the hike's screen open.
        for index in 0...2 {
            session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[index])
        }

        #expect(session.walkedHikeID == hike.id, "coming back to the trail is a walk of its own")
    }

    /// A fix refused before matching says nothing about whether the hiker has
    /// left.
    @Test("a rejected background fix leaves the boundary standing")
    func rejectedBackgroundFixDoesNotRearm() async {
        let hike = selectedHike()
        let profile = RouteProfile(route: hike.route)
        let tracker = relaunchedTracker()
        let session = TrailWalkSession(context: context, tracker: tracker)
        endedWalk(on: hike, profile: profile, session: session)

        let offTheRidge = CLLocationCoordinate2D(latitude: 37.3340, longitude: -122.0400)
        await deliver(fix(at: offTheRidge, age: LocationFixPolicy.backgroundMaximumAge + 60))
        #expect(!session.canStart(hike), "a cached fix from before the End proves nothing")

        await deliver(fix(at: offTheRidge, accuracy: RouteProfile.followMatchThresholdMeters + 100))
        #expect(!session.canStart(hike), "nor does one that cannot say which side of the trail it is on")

        session.recordForegroundMatch(hike: hike, profile: profile, distance: profile.distances[0])
        #expect(session.walkedHikeID == nil, "so End still stands, and no second walk starts")
    }
}
}
