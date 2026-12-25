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
        locationManager: LocationManager? = nil
    ) throws {
        let defaults = Scratch.defaults()
        store = WeatherReadingStore(defaults: defaults)
        manager = WeatherManager(
            store: store,
            notifier: notifier,
            widgetPublisher: widget.publisher,
            readings: forecasts
        )
        container = try Fixture.modelContainer()
        model = Fixture.appModel(
            in: container,
            tiles: sandbox,
            location: locationManager,
            weather: manager,
            defaults: defaults
        )
    }
}
