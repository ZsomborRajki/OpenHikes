//
//  Fixture+AppModel.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import SwiftData

extension Fixture {
    /// Has no live location and none of the app's settings. The caller holds `tiles`, whose folder goes with it.
    static func appModel(
        in container: ModelContainer,
        tiles: TileSandbox,
        recorder: HikeRecorder? = nil,
        location: LocationManager? = nil,
        weather: WeatherManager? = nil,
        lines: SelectedLine = SelectedLine(),
        routingGraph: (any TrailGraphProviding)? = nil,
        defaults: UserDefaults = Scratch.defaults()
    ) -> OpenHikesModel {
        OpenHikesModel(
            container: container,
            backgroundTracker: BackgroundTrailTracker(
                container: container,
                monitor: StubLocationMonitor(),
                regionMonitor: FakeTrailRegionMonitor(),
                defaults: defaults,
                lines: lines
            ),
            autoSaveController: AutoSaveController(store: tiles.store, drainInterval: nil, lines: lines),
            hikeRecorder: recorder ?? Self.recorder(in: container),
            locationManager: location ?? LocationManager(manager: DormantLocationSource()),
            weatherManager: weather ?? WeatherManager(widgetPublisher: .inert),
            routingGraphProvider: routingGraph,
            selectedLine: lines,
            defaults: defaults
        )
    }
}
