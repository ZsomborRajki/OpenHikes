//
//  WeatherPollHarness.swift
//  OpenHikesTests
//
//  The model whose real poll loop (``OpenHikesModel/pollWeather(policy:)``)
//  the weather poll suites drive, with every service around it the case's own.
//

import Foundation
@testable import OpenHikes
import SwiftData
import Testing

@MainActor
struct WeatherPollHarness {
    let widget = WeatherWidgetLog()
    let store: WeatherReadingStore
    let manager: WeatherManager
    let model: OpenHikesModel
    let container: ModelContainer
    private let sandbox = TileSandbox()

    init(
        forecasts: any WeatherReadingFetching,
        notifier: (any MovementReminderNotifying)? = nil,
        locationManager: LocationManager = LocationManager()
    ) throws {
        let defaults = try #require(UserDefaults(suiteName: "weather-poll-\(UUID().uuidString)"))
        store = WeatherReadingStore(defaults: defaults)
        manager = WeatherManager(
            store: store,
            notifier: notifier,
            widgetPublisher: widget.publisher,
            readings: forecasts
        )
        container = try Fixture.modelContainer()
        model = OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                defaults: defaults
            ),
            autoSaveController: AutoSaveController(store: sandbox.store, drainInterval: nil),
            hikeRecorder: HikeRecorder(container: container),
            locationManager: locationManager,
            weatherManager: manager,
            defaults: defaults
        )
    }
}
