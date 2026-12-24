//
//  BackgroundTrackingSelectionTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

extension WidgetFeedSuites {
/// Monitoring follows the *selection*, not just the settings toggle.
///
/// Serialized with the other feed suites: selecting a hike publishes a
/// snapshot to the App Group file they share, even though nothing here
/// asserts on it.
@Suite("Background tracking selection arming", .serialized)
final class BackgroundTrackingSelectionTests {
    private let fixture: TrackerFixture

    private var defaults: UserDefaults { fixture.defaults }
    private var monitor: StubLocationMonitor { fixture.monitor }

    /// The state a user who has turned the feature on and answered the prompt
    /// is in: everything armed except for the selection each test supplies.
    init() throws {
        fixture = try TrackerFixture()
        defaults.set(true, forKey: SettingsSwitch.backgroundTracking.key)
        monitor.authorization = .always
        SharedStore.clear()
    }

    deinit {
        SharedStore.clear()
    }

    /// Monitoring left armed by a closed trail would stay armed until the user
    /// turned the settings switch off.
    @Test("deselecting the trail stops monitoring")
    func deselectingStops() throws {
        try fixture.selectHike()
        let tracker = fixture.launch()
        #expect(monitor.isMonitoring, "precondition: a launch with a selection arms")

        tracker.hikeSelectionChanged(to: nil)

        #expect(monitor.stopCount == 1)
        #expect(!monitor.isMonitoring, "no trail, nothing for a wake-up to do")
    }

    /// And the toggle stays on across it: it is a standing preference, so
    /// picking a trail again has to arm monitoring without the user going
    /// back to Settings.
    @Test("selecting a trail with tracking already on arms monitoring")
    func selectingArms() throws {
        let tracker = fixture.launch()
        #expect(monitor.startCount == 0, "precondition: nothing selected, nothing armed")

        tracker.hikeSelectionChanged(to: try fixture.saveHike())

        #expect(monitor.startCount == 1)
        #expect(monitor.isMonitoring)
    }

    /// The selection is one condition among several, not a replacement for
    /// the others.
    @Test("selecting a trail with tracking off arms nothing")
    func selectingWithTrackingOffArmsNothing() throws {
        let tracker = fixture.launch()
        defaults.set(false, forKey: SettingsSwitch.backgroundTracking.key)

        tracker.hikeSelectionChanged(to: try fixture.saveHike())

        #expect(monitor.startCount == 0)
    }

    /// Swapping one trail for another is a selection the feed can serve, so
    /// it must not stand monitoring down on the way through.
    @Test("swapping one trail for another leaves monitoring armed")
    func swappingTrailsStaysArmed() throws {
        try fixture.selectHike()
        let tracker = fixture.launch()

        tracker.hikeSelectionChanged(to: try fixture.saveHike())

        #expect(monitor.isMonitoring)
        #expect(monitor.stopCount == 0)
    }
}
}
