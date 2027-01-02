//
//  Fixture+AppModel.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import SwiftData

extension Fixture {
    /// Has no live location, weather or settings of the app's.
    static func appModel(
        in container: ModelContainer,
        tiles: TileSandbox,
        recorder: HikeRecorder? = nil,
        location: LocationManager? = nil,
        weather: WeatherManager? = nil,
        lines: SelectedLine = SelectedLine(),
        walk: TrailWalkSession? = nil,
        trailGraph: (any TrailGraphProviding)? = nil,
        routingGraph: (any TrailGraphProviding)? = nil,
        defaults: UserDefaults = Scratch.defaults(),
        lifecycleCenter: NotificationCenter = NotificationCenter(),
        startupIssue: StorageStartupIssue? = nil
    ) -> OpenHikesModel {
        OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                regionMonitor: FakeTrailRegionMonitor(),
                defaults: defaults,
                widgetReload: TrailWidgetReload(reload: { /* No widget is redrawn for a test. */ }),
                lines: lines,
                basemaps: TrailBasemapRenderer()
            ),
            autoSaveController: AutoSaveController(store: tiles.store, drainInterval: nil, lines: lines),
            hikeRecorder: recorder ?? Self.recorder(in: container),
            locationManager: location ?? LocationManager(manager: DormantLocationSource()),
            weatherManager: weather ?? WeatherManager(widgetPublisher: .inert, readings: PromptForecasts()),
            trailGraphProvider: trailGraph,
            routingGraphProvider: routingGraph,
            walkSession: walk,
            selectedLine: lines,
            defaults: defaults,
            lifecycleCenter: lifecycleCenter,
            startupIssue: startupIssue
        )
    }
}
