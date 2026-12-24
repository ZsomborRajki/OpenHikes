//
//  BackgroundTrackingProximityTests.swift
//  OpenHikesTests
//
//  The fourth arming condition: whether the phone is near the trail. The
//  toggle, the authorization and the selection are `BackgroundTrackingTests`'.
//
//  The app holds no coordinate for this. It registers a region and asks the
//  system, so the fake below answers in the three states a condition can be
//  in.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

/// The system's side of the region gate. An actor, so the tracker reaches it
/// with `await`, as it reaches `CLMonitor`.
actor FakeTrailRegionMonitor: TrailRegionMonitor {
    private(set) var registeredRegion: TrailRegion?
    private(set) var setRegionCount = 0
    private(set) var observerCount = 0
    private var state: TrailRegionState
    private var onChange: (@MainActor @Sendable (TrailRegionState) -> Void)?

    /// - Parameter state: what the system already says at a launch, accrued by
    ///   a *previous* process's registration.
    init(state: TrailRegionState = .unknown) {
        self.state = state
    }

    func setRegion(_ region: TrailRegion?) {
        registeredRegion = region
        setRegionCount += 1
        // As CoreLocation does: a freshly added condition starts unknown,
        // whatever was said about the one it replaced.
        state = .unknown
    }

    func currentState() -> TrailRegionState { state }

    func startObserving(_ onChange: @escaping @MainActor @Sendable (TrailRegionState) -> Void) {
        self.onChange = onChange
        observerCount += 1
    }

    /// Delivers a crossing, as the system would. When it returns, the tracker
    /// has taken the arming decision this state changes.
    func deliver(_ next: TrailRegionState) async {
        state = next
        await onChange?(next)
    }
}

// Nested in the widget-feed group because selecting a trail publishes the App
// Group snapshot, a file those suites share.
extension WidgetFeedSuites {
@Suite("Background tracking proximity", .serialized)
final class BackgroundTrackingProximityTests {
    private let fixture: TrackerFixture

    private var monitor: StubLocationMonitor { fixture.monitor }

    init() throws {
        fixture = try TrackerFixture()
        fixture.defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        monitor.authorization = .always
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    private func relaunch(
        saying state: TrailRegionState
    ) async -> (tracker: BackgroundTrailTracker, region: FakeTrailRegionMonitor) {
        let region = FakeTrailRegionMonitor(state: state)
        let tracker = fixture.launch(regionMonitor: region)
        await tracker.waitForTrailRegionWatch()
        return (tracker, region)
    }

    /// An armed registration outlives the process, and leaves the system's
    /// background-location indicator up after a force-quit.
    @Test("a launch outside the trail's region stands monitoring down")
    func launchOutsideTheRegionStandsDown() async throws {
        try fixture.selectHike()

        _ = await relaunch(saying: .outside)

        // The end state and not the call count: the launch arms before the
        // system has answered (`launchIsArmedBeforeTheAnswerLands`).
        #expect(!monitor.isMonitoring)
        #expect(monitor.stopCount >= 1, "the registration a previous launch left is cancelled here")
    }

    @Test("a launch inside the trail's region arms monitoring")
    func launchInsideTheRegionArms() async throws {
        try fixture.selectHike()

        _ = await relaunch(saying: .inside)

        #expect(monitor.startCount >= 1)
        #expect(monitor.isMonitoring)
    }

    /// Unknown is a condition not evaluated yet, or none at all: a fresh
    /// install, a trail too large to fence, Always never granted. None of them
    /// says the phone is far away.
    @Test("a launch the system has no answer for arms monitoring")
    func launchWithNoAnswerArms() async throws {
        try fixture.selectHike()

        _ = await relaunch(saying: .unknown)

        #expect(monitor.startCount >= 1, "unknown is not far")
    }

    /// Opening a `CLMonitor` takes an await, and a launch started to hand over
    /// one fix cannot wait for it.
    @Test("a launch is armed before the system has answered")
    func launchIsArmedBeforeTheAnswerLands() throws {
        try fixture.selectHike()

        fixture.launch(regionMonitor: FakeTrailRegionMonitor(state: .outside))

        #expect(monitor.isMonitoring, "fail open until the system says otherwise")
    }

    /// The feed keeps a walk's coverage right with the phone in a pocket, and
    /// the registered condition can be another trail's.
    @Test("a walk under way arms monitoring wherever the phone is")
    func aWalkArmsRegardlessOfRegion() async throws {
        let hike = try fixture.selectHike()
        let (tracker, _) = await relaunch(saying: .outside)
        #expect(!monitor.isMonitoring, "precondition: the region gate is holding it down")
        let armsBefore = monitor.startCount

        tracker.walkDidStart(hikeID: hike.id)

        #expect(monitor.startCount == armsBefore + 1)
        #expect(monitor.isMonitoring)
    }

    /// With monitoring down, no feed of the tracker's is left to notice the
    /// hiker arriving. The system delivers the crossing whether or not the app
    /// is running.
    @Test("crossing into the region re-arms a launch that stood down")
    func arrivingAtTheTrailReArms() async throws {
        try fixture.selectHike()
        let (_, region) = await relaunch(saying: .outside)
        #expect(!monitor.isMonitoring, "precondition")
        let armsBefore = monitor.startCount

        await region.deliver(.inside)

        #expect(monitor.startCount == armsBefore + 1)
        #expect(monitor.isMonitoring)
    }

    @Test("crossing out of the region stands monitoring down")
    func leavingTheRegionStandsDown() async throws {
        try fixture.selectHike()
        let (_, region) = await relaunch(saying: .inside)
        #expect(monitor.isMonitoring, "precondition: armed at the trailhead")

        await region.deliver(.outside)

        #expect(!monitor.isMonitoring)
        #expect(monitor.stopCount >= 1)
    }

    /// The crossing that relaunched the process is delivered through the event
    /// stream, and CoreLocation stops monitoring conditions whose events
    /// nothing receives.
    @Test("a launch starts observing the system's events")
    func launchObservesEvents() async throws {
        try fixture.selectHike()

        let (_, region) = await relaunch(saying: .outside)

        #expect(await region.observerCount == 1)
    }

    /// Computed off the main actor along with the widget snapshot, so this
    /// waits for that publication.
    @Test("selecting a trail registers the region a later launch asks about")
    func selectingRegistersTheRegion() async throws {
        let hike = try fixture.saveHike()
        let (tracker, region) = await relaunch(saying: .unknown)

        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        let registered = try #require(await region.registeredRegion)
        let onTheTrail = try #require(Fixture.ridgeRoute.first).clCoordinate
        let separation = CLLocation(latitude: registered.latitude, longitude: registered.longitude)
            .distance(from: CLLocation(latitude: onTheTrail.latitude, longitude: onTheTrail.longitude))
        #expect(separation <= registered.radiusMeters)
    }

    @Test("deselecting removes the registered region")
    func deselectingRemovesTheRegion() async throws {
        try fixture.selectHike()
        let (tracker, region) = await relaunch(saying: .inside)

        tracker.hikeSelectionChanged(to: nil)
        await tracker.waitForSelectionPublish()

        #expect(await region.registeredRegion == nil)
        #expect(await region.setRegionCount >= 1, "removed, not merely never set")
        #expect(!monitor.isMonitoring)
    }

    /// The deselection is cut off before it has taken anything down, and waits
    /// for the walk to end.
    @Test("a walk that starts during a deselection leaves no region behind")
    func walkDuringADeselectionRemovesTheRegion() async throws {
        let hike = try fixture.selectHike()
        let (tracker, region) = await relaunch(saying: .inside)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()
        try #require(await region.registeredRegion != nil)

        tracker.hikeSelectionChanged(to: nil)
        tracker.walkDidStart(hikeID: try fixture.saveHike(route: Fixture.loopRoute).id)
        tracker.walkDidEnd(final: nil)
        await tracker.waitForLiveFixPublish()
        await tracker.waitForSelectionPublish()

        #expect(await region.registeredRegion == nil)
        #expect(!monitor.isMonitoring)
        #expect(SharedStore.load() == nil)
    }
}
}
