//
//  WalkMoveTests.swift
//  OpenHikesTests
//
//  A followed walk moved on by the map's own location, through the model
//  that joins the two, with Background Trail Tracking off and no hike's
//  screen up: the hiker reading another screen as they walk. The last cases
//  are the two feeds that can report the same ground, which must not count
//  it twice.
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

extension WidgetFeedSuites {
/// Beside the other suites that write the App Group's payload.
@MainActor
@Suite("Walk moves", .serialized)
final class WalkMoveTests {
    nonisolated private final class ReloadCount: Sendable {
        private let count = Mutex(0)

        var value: Int { count.withLock { $0 } }

        func add() { count.withLock { $0 += 1 } }
    }

    private static let spacingMeters = 50.0
    private static let metersPerDegree = 111_320.0
    /// About a walking pace over ``stride``.
    private static let strideSeconds: TimeInterval = 360
    private static let stride = 450.0

    /// 4 km due north, a point every 50 m.
    private static let route = (0...80).map { index in
        RouteCoordinate(
            latitude: 47.63 + Double(index) * spacingMeters / metersPerDegree,
            longitude: 12.86,
            elevation: 600
        )
    }

    private let clock = TestClock()
    private let container: ModelContainer
    private let model: OpenHikesModel
    private let tracker: BackgroundTrailTracker
    private let session: TrailWalkSession
    private let monitor = StubLocationMonitor()
    private let reloads = ReloadCount()
    private let sandbox = TileSandbox()
    private let hike: Hike
    private let profile: RouteProfile

    init() throws {
        SharedStore.clear()
        container = try Fixture.modelContainer()
        let context = container.mainContext
        hike = Fixture.hike(in: context, title: "Ridge", route: Self.route)
        try context.save()
        profile = RouteProfile(route: hike.route)
        let defaults = Scratch.defaults()
        try #require(!defaults.isOn(.backgroundTracking), "the premise: the switch is off unless turned on")
        tracker = BackgroundTrailTracker(
            container: container,
            monitor: monitor,
            regionMonitor: FakeTrailRegionMonitor(),
            defaults: defaults,
            clock: clock.read,
            widgetReload: TrailWidgetReload(reload: { [reloads] in reloads.add() })
        )
        session = TrailWalkSession(
            context: context,
            tracker: tracker,
            reminders: MovementReminderHarness.harness(clock: clock).controller,
            clock: clock.read
        )
        model = OpenHikesModel(
            container: container,
            backgroundTracker: tracker,
            autoSaveController: AutoSaveController(store: sandbox.store, drainInterval: nil),
            hikeRecorder: Fixture.recorder(in: container, clock: clock),
            locationManager: LocationManager(manager: DormantLocationSource(), clock: clock.read),
            weatherManager: WeatherManager(widgetPublisher: .inert),
            walkSession: session,
            defaults: defaults
        )
    }

    deinit {
        SharedStore.clear()
    }

    private func fix(north: Double, east: Double = 0, age: TimeInterval = 0) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: 47.63 + north / Self.metersPerDegree,
                longitude: 12.86 + east / (Self.metersPerDegree * cos(47.63 * .pi / 180))
            ),
            altitude: 600,
            horizontalAccuracy: 10,
            verticalAccuracy: -1,
            course: -1,
            speed: -1,
            timestamp: clock.now.addingTimeInterval(-age)
        )
    }

    /// Hands the map's location a fix, as Core Location does, and waits for
    /// whatever the tracker made of it.
    private func deliverToMap(north: Double, east: Double = 0) async {
        model.locationManager.locationManager(
            CLLocationManager(),
            didUpdateLocations: [fix(north: north, east: east)]
        )
        await tracker.waitForLiveFixPublish()
    }

    /// Hands the tracker a significant change, as Background Trail Tracking
    /// has Core Location do.
    private func deliverSignificantChange(north: Double, age: TimeInterval = 0) async {
        monitor.deliver(fix(north: north, age: age))
        await tracker.waitForLiveFixPublish()
    }

    /// Selects the hike and starts a walk along it, matched where the hiker
    /// stands, with the screen that did both then closed.
    private func startWalking() async throws {
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        #expect(session.start(hike: hike, profile: profile))
        await deliverToMap(north: 0)
        try #require(session.isWalking(hike.id))
    }

    // MARK: No screen, no Background Trail Tracking

    @Test("a walk goes on as the hiker moves, with no hike's screen up")
    func theWalkGoesOn() async throws {
        try await startWalking()
        let left = session.metersLeft

        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: Self.stride)

        let covered = Self.stride / profile.totalDistanceMeters
        #expect(session.coveredFraction.isApproximatelyEqual(to: covered, absoluteTolerance: 0.005))
        #expect(session.metersLeft.isApproximatelyEqual(to: left - Self.stride, absoluteTolerance: 5))
        let snapshot = try #require(SharedStore.load())
        #expect(snapshot.walk?.coveredFraction == session.coveredFraction, "and the widget has it")
        #expect(
            try #require(snapshot.liveFix).distanceAlongRouteMeters
                .isApproximatelyEqual(to: Self.stride, absoluteTolerance: 5)
        )
    }

    @Test("a hiker who leaves the trail is asked about it, with no hike's screen up")
    func leavingTheTrailIsNoticed() async throws {
        try await startWalking()

        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: Self.stride, east: 400)
        #expect(session.offTrailQuestion == nil, "one fix off the trail is not a departure")
        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: 2 * Self.stride, east: 400)

        #expect(session.offTrailQuestion?.hikeID == hike.id)
    }

    @Test("a walk the hike's screen proposed is confirmed after the screen is closed")
    func aProposedWalkIsConfirmed() async {
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        session.recordForegroundMatch(hike: hike, profile: profile, distance: 0, at: clock.now)
        #expect(session.walkedHikeID == nil, "precondition: only proposed")

        for leg in 1...2 {
            clock.advance(by: Self.strideSeconds)
            await deliverToMap(north: Double(leg) * Self.stride)
        }

        #expect(session.walkedHikeID == hike.id)
        #expect(session.coveredFraction > 0)
    }

    @Test("a hike that is only selected gets its live position and no walk")
    func aSelectedHikeIsNotWalked() async throws {
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        for leg in 0...3 {
            await deliverToMap(north: Double(leg) * Self.stride)
            clock.advance(by: Self.strideSeconds)
        }

        #expect(session.walkedHikeID == nil)
        #expect(
            try #require(SharedStore.load()?.liveFix).distanceAlongRouteMeters
                .isApproximatelyEqual(to: 3 * Self.stride, absoluteTolerance: 5)
        )
    }

    @Test("a paused walk is seen and not walked")
    func aPausedWalkStandsStill() async throws {
        try await startWalking()
        #expect(session.pause())
        await tracker.waitForLiveFixPublish()
        let covered = session.coveredFraction

        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: Self.stride)

        #expect(session.coveredFraction == covered)
        #expect(session.record?.lastMatchedAt == clock.now)
        #expect(SharedStore.load()?.walk?.state == .paused)
    }

    // MARK: Two feeds

    /// Background Trail Tracking on, and the app in front: a significant
    /// change and the map's move are the same few steps.
    @Test("one move both feeds report is matched and drawn once, whichever is first")
    func oneMoveIsCountedOnce() async throws {
        try await startWalking()
        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: Self.stride)
        let afterMap = (session.record, reloads.value)

        clock.advance(by: 10)
        await deliverSignificantChange(north: Self.stride + 12)
        #expect(session.record == afterMap.0)
        #expect(reloads.value == afterMap.1)

        clock.advance(by: Self.strideSeconds)
        await deliverSignificantChange(north: 2 * Self.stride)
        let afterChange = (session.record, reloads.value)
        #expect(afterChange.1 == afterMap.1 + 1, "a move of its own is drawn")
        clock.advance(by: 10)
        await deliverToMap(north: 2 * Self.stride + 12)
        #expect(session.record == afterChange.0)
        #expect(reloads.value == afterChange.1)
    }

    @Test("one spot both feeds report does not set a proposed walk off")
    func oneSpotIsNotTwoSteps() async {
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        session.recordForegroundMatch(hike: hike, profile: profile, distance: 0, at: clock.now)

        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: Self.stride)
        clock.advance(by: 10)
        // Near enough to the next point of the line to be matched at it.
        await deliverSignificantChange(north: Self.stride + 40)

        #expect(session.walkedHikeID == nil)
    }

    @Test("an older significant change moves nothing back")
    func anOlderFixMovesNothingBack() async throws {
        try await startWalking()
        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: Self.stride)
        let after = (session.record, reloads.value, SharedStore.load()?.liveFix)

        await deliverSignificantChange(north: 150, age: 240)

        #expect(session.record == after.0)
        #expect(reloads.value == after.1)
        #expect(SharedStore.load()?.liveFix == after.2)
    }

    // MARK: The hike's screen up

    /// The loop is handed every fix the moves are picked from, so what the
    /// move would add is a second opinion: here one that is off the trail.
    @Test("a hike's screen that is matching fixes keeps the moves to itself, and gives them back")
    func theScreenKeepsItsMoves() async throws {
        try await startWalking()
        let before = session.record

        await tracker.whileScreenFollows(hike.id, isMatching: { true }, {
            for leg in 1...2 {
                clock.advance(by: Self.strideSeconds)
                await deliverToMap(north: Double(leg) * Self.stride, east: 400)
            }
        })
        #expect(session.record == before, "coverage, direction and all")
        #expect(session.offTrailQuestion == nil, "and the dwell is the loop's to time")

        await tracker.whileScreenFollows(hike.id, isMatching: { false }, {
            clock.advance(by: Self.strideSeconds)
            await deliverToMap(north: Self.stride)
        })
        #expect(session.record != before, "a loop that matches nothing keeps nothing")

        clock.advance(by: Self.strideSeconds)
        await deliverToMap(north: 2 * Self.stride)
        #expect(session.record?.lastMatchedAt == clock.now, "nor does one that has ended")
    }

    @Test("another hike's screen leaves the walked hike its moves")
    func anotherHikesScreenKeepsNothing() async throws {
        try await startWalking()
        let covered = session.coveredFraction

        await tracker.whileScreenFollows(UUID(), isMatching: { true }, {
            clock.advance(by: Self.strideSeconds)
            await deliverToMap(north: Self.stride)
        })

        #expect(session.coveredFraction > covered)
    }
}
}
