//
//  BackgroundTrackingRegionGateTests.swift
//  OpenHikesTests
//
//  Who is allowed to have a region registered with the system, which is a
//  different question from what the app does with the answer —
//  `BackgroundTrackingProximityTests` owns that one, and every launch in it has
//  the feature switched on.
//
//  The registration is the part that outlives the process. A condition added to
//  a `CLMonitor` persists until it is removed, so it survives a force-quit and
//  the system will relaunch this app when the phone crosses it. That is exactly
//  what Background Trail Tracking is for and exactly what its switch being off
//  is meant to mean, so the switch has to reach it.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

// Nested in the widget-feed group for the reason `BackgroundTrackingProximityTests`
// gives: selecting a trail publishes the App Group snapshot, and that file is
// shared with the suites there.
extension WidgetFeedSuites {
@Suite("Background tracking region gate", .serialized)
final class BackgroundTrackingRegionGateTests {
    private let fixture: TrackerFixture

    private var defaults: UserDefaults { fixture.defaults }
    private var monitor: StubLocationMonitor { fixture.monitor }

    init() throws {
        fixture = try TrackerFixture()
        monitor.authorization = .always
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    /// A region a build that registered one regardless of the toggle left
    /// behind, which is the state this gate has to be able to get out of.
    private func inheritedCondition() async -> FakeTrailRegionMonitor {
        let regionMonitor = FakeTrailRegionMonitor()
        await regionMonitor.setRegion(
            TrailRegion(route: Fixture.ridgeRoute.map(\.clCoordinate))
        )
        return regionMonitor
    }

    /// The upgrade path, and the reason the clearing happens at launch rather
    /// than only where the switch is flipped: a hiker whose phone is already
    /// carrying a condition never flips anything, so nothing else would ever
    /// take it away.
    @Test("a launch with the feature off removes a condition an earlier build left")
    func launchWithTheFeatureOffRemovesAnInheritedCondition() async throws {
        try fixture.selectHike()
        let regionMonitor = await inheritedCondition()
        let registrationsBefore = await regionMonitor.setRegionCount

        await fixture.launch(regionMonitor: regionMonitor).waitForTrailRegionWatch()

        #expect(await regionMonitor.registeredRegion == nil)
        #expect(await regionMonitor.setRegionCount == registrationsBefore + 1)
        #expect(defaults.bool(forKey: SettingsKey.trailRegionCleared))
    }

    /// And the reason it is remembered: with the feature off there is nothing
    /// left to remove, and asking again costs a `CLLocationManager` and an XPC
    /// connection on every launch for an answer that cannot change.
    @Test("a later launch with the feature off does not open the monitor at all")
    func aClearedLaunchAsksNothing() async throws {
        try fixture.selectHike()
        defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        let regionMonitor = FakeTrailRegionMonitor()

        await fixture.launch(regionMonitor: regionMonitor).waitForTrailRegionWatch()

        #expect(await regionMonitor.setRegionCount == 0)
        #expect(await regionMonitor.observerCount == 0)
    }

    /// Opening a trail is not consent to a standing geofence. The switch in
    /// Settings is.
    @Test("selecting a trail with the feature off registers no condition")
    func selectionWithTheFeatureOffRegistersNothing() async throws {
        defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        let regionMonitor = FakeTrailRegionMonitor()
        let tracker = fixture.launch(regionMonitor: regionMonitor)
        let hike = try fixture.saveHike()

        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        #expect(await regionMonitor.setRegionCount == 0)
        #expect(await regionMonitor.registeredRegion == nil)
    }

    /// Always is the other half: `CLMonitor` cannot evaluate a condition
    /// without it, so one registered then is a geofence nothing can read and
    /// nothing will remove.
    @Test("selecting a trail without Always registers no condition")
    func selectionWithoutAlwaysRegistersNothing() async throws {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        monitor.authorization = .whenInUse
        let regionMonitor = FakeTrailRegionMonitor()
        let tracker = fixture.launch(regionMonitor: regionMonitor)
        let hike = try fixture.saveHike()

        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        #expect(await regionMonitor.setRegionCount == 0)
    }

    /// The feature working, which none of the above may break.
    @Test("selecting a trail with the feature on registers its region")
    func selectionWithTheFeatureOnRegisters() async throws {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        defaults.set(true, forKey: SettingsKey.trailRegionCleared)
        let regionMonitor = FakeTrailRegionMonitor()
        let tracker = fixture.launch(regionMonitor: regionMonitor)
        let hike = try fixture.saveHike()

        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForSelectionPublish()

        #expect(await regionMonitor.registeredRegion != nil)
        #expect(
            !defaults.bool(forKey: SettingsKey.trailRegionCleared),
            "something is registered again, so the cached answer is no longer true"
        )
    }

    /// Turning the feature off has to *remove* the condition, not merely stop
    /// arming on what it says. Leaving it is what left a standing geofence —
    /// and the background launches it buys — behind a switch the hiker had
    /// turned off.
    @Test("turning the feature off removes the registered condition")
    func turningTheFeatureOffRemovesTheCondition() async throws {
        try fixture.selectHike()
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        let regionMonitor = await inheritedCondition()
        let tracker = fixture.launch(regionMonitor: regionMonitor)
        await tracker.waitForTrailRegionWatch()
        #expect(await regionMonitor.registeredRegion != nil, "precondition")

        defaults.set(false, forKey: SettingsSwitch.backgroundTracking.key)
        tracker.setEnabled(false)
        await tracker.waitForTrailRegionWatch()

        #expect(await regionMonitor.registeredRegion == nil)
        #expect(defaults.bool(forKey: SettingsKey.trailRegionCleared))
    }

    /// Every launch syncs the region twice: `init` does it, and again when
    /// CoreLocation reports the authorization the app already has. The
    /// "already cleared" flag is written only at the end of the first, so the
    /// second has to wait for it and look again.
    @Test("a launch told its authorization twice removes the condition once")
    func aSecondSyncDoesNotRemoveAgain() async throws {
        try fixture.selectHike()
        let regionMonitor = await inheritedCondition()
        let registrationsBefore = await regionMonitor.setRegionCount

        let tracker = fixture.launch(regionMonitor: regionMonitor)
        monitor.reportAuthorizationUnchanged()
        await tracker.waitForTrailRegionWatch()

        #expect(await regionMonitor.setRegionCount == registrationsBefore + 1)
        #expect(await regionMonitor.registeredRegion == nil)
        #expect(defaults.bool(forKey: SettingsKey.trailRegionCleared))
    }

    /// Watched even so: a trail selected later registers a region of its own.
    @Test("a launch with nothing selected removes the condition an earlier one left, and watches")
    func launchWithNothingSelectedRemovesTheCondition() async {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        let regionMonitor = await inheritedCondition()

        await fixture.launch(regionMonitor: regionMonitor).waitForTrailRegionWatch()

        #expect(await regionMonitor.registeredRegion == nil)
        #expect(await regionMonitor.observerCount == 1)
    }

    @Test("a trail selected before that removal has run keeps its own region")
    func aSelectionOutrunsTheRemoval() async throws {
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        let regionMonitor = await inheritedCondition()
        let registrationsBefore = await regionMonitor.setRegionCount
        let hike = try fixture.saveHike()

        let tracker = fixture.launch(regionMonitor: regionMonitor)
        tracker.hikeSelectionChanged(to: hike)
        await tracker.waitForTrailRegionWatch()
        await tracker.waitForSelectionPublish()

        #expect(await regionMonitor.registeredRegion != nil)
        #expect(await regionMonitor.setRegionCount == registrationsBefore + 1, "registered, and nothing removed")
    }

    /// The same twice-per-launch pair on the other branch. Asking the system
    /// where the phone is costs a round trip, and the answer to the second
    /// question is the answer to the first.
    @Test("a launch told its authorization twice watches the region once")
    func aSecondSyncDoesNotWatchAgain() async throws {
        try fixture.selectHike()
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        let regionMonitor = FakeTrailRegionMonitor()

        let tracker = fixture.launch(regionMonitor: regionMonitor)
        monitor.reportAuthorizationUnchanged()
        await tracker.waitForTrailRegionWatch()

        #expect(await regionMonitor.observerCount == 1)
    }

    /// A launch with the feature on is untouched by any of this: it watches,
    /// and the selection that follows registers.
    @Test("a launch with the feature on watches the region")
    func launchWithTheFeatureOnWatches() async throws {
        try fixture.selectHike()
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        let regionMonitor = FakeTrailRegionMonitor()

        await fixture.launch(regionMonitor: regionMonitor).waitForTrailRegionWatch()

        #expect(await regionMonitor.observerCount == 1)
        #expect(await regionMonitor.setRegionCount == 0, "a launch watches; a selection registers")
    }
}
}
