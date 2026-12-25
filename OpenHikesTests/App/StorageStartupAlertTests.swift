//
//  StorageStartupAlertTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import SwiftData
import SwiftUI
import Testing

/// A real ``OpenHikesModel`` carrying a chosen ``StorageStartupIssue``, with
/// every dependency that would otherwise reach a singleton handed in.
///
/// A class so it owns the tile sandbox for as long as the model does: the
/// controller holds the store, the store holds the cache, and the cache's
/// directories go when this does.
@MainActor
final class StartupModelProbe {
    let model: OpenHikesModel
    // periphery:ignore - assigned and never read on purpose; TileSandbox deletes
    // its directory on deinit, and the model above is still using it.
    private let sandbox: TileSandbox

    init(startupIssue: StorageStartupIssue?) throws {
        let container = try Fixture.modelContainer()
        let tiles = TileSandbox()
        sandbox = tiles
        // Two suites rather than one, because the tracker and the model both
        // write settings and neither should read the other's.
        let trackerDefaults = Scratch.defaults()
        let modelDefaults = Scratch.defaults()
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                defaults: trackerDefaults
            ),
            // No drain interval: this model exists to answer a question about
            // one property, and a timer draining an empty store until the test
            // ends is work nothing here observes.
            autoSaveController: AutoSaveController(store: tiles.store, drainInterval: nil),
            hikeRecorder: HikeRecorder(
                container: container,
                photoStore: HikePhotoStore(storageRoot: Scratch.path()),
                journalDirectory: Scratch.path()
            ),
            locationManager: LocationManager(),
            weatherManager: WeatherManager(widgetPublisher: .inert),
            defaults: modelDefaults,
            startupIssue: startupIssue
        )
    }
}

/// ``OpenHikesModel/showingStorageStartupIssue``, which `OpenHikesView` gives
/// the alert. One that never reads `true` shows nothing at all, and one that
/// never returns to `false` presents the alert again forever.
@Suite("Storage startup alert")
struct StorageStartupAlertTests {
    @Test("an issue raises the alert, and dismissing it puts the alert away for good")
    func bindingTurnsOnAndOffAgain() throws {
        let probe = try StartupModelProbe(startupIssue: StorageStartupIssue(underlyingDescription: "corrupt"))
        let binding = probe.model.showingStorageStartupIssue

        #expect(binding.wrappedValue, "a launch that failed has to present something")

        binding.wrappedValue = false

        #expect(probe.model.startupIssue == nil, "dismissal has to clear the state the getter reads")
        #expect(!binding.wrappedValue, "an alert that re-presents itself cannot be dismissed at all")
        #expect(!probe.model.storageIsDurable, "the hiker has put the alert away, not opened the store")
    }

    @Test("a healthy launch presents nothing")
    func bindingStaysDownOnAHealthyLaunch() throws {
        let probe = try StartupModelProbe(startupIssue: nil)

        #expect(!probe.model.showingStorageStartupIssue.wrappedValue)
        #expect(probe.model.storageIsDurable)
    }

    /// The alert only ever appears if writing the issue invalidates the body
    /// that reads the binding. `@ObservationIgnored` on `startupIssue` would
    /// leave every assertion above passing and the alert permanently invisible.
    @Test("setting the issue notifies observers, which is what draws the alert")
    func startupIssueIsObserved() async throws {
        let probe = try StartupModelProbe(startupIssue: nil)
        let observed = ObservationCounter { _ = probe.model.showingStorageStartupIssue.wrappedValue }

        probe.model.startupIssue = StorageStartupIssue(underlyingDescription: "corrupt")

        // The notification is synchronous but the counter's re-registration
        // hops, so wait on the effect by name rather than on a yield count.
        await settleDelegateHop(until: "the observation of startupIssue to have fired") {
            observed.count > 0
        }
        #expect(observed.count > 0)
    }
}
