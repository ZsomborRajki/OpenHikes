//
//  TrackerFixture.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData

/// A `BackgroundTrailTracker` over a store, defaults and a monitor of its own.
///
/// A suite keeps it in a property, or nothing keeps the tracker alive: the
/// monitor holds its delegate weakly, as CoreLocation does.
final class TrackerFixture {
    let context: ModelContext
    let defaults = Scratch.defaults()
    let monitor = StubLocationMonitor()
    private(set) var tracker: BackgroundTrailTracker?

    init() throws {
        context = try Fixture.modelContext()
    }

    func saveHike(route: [RouteCoordinate] = Fixture.ridgeRoute) throws -> Hike {
        let hike = Fixture.hike(in: context, route: route)
        try context.save()
        return hike
    }

    /// Saves a hike as the selection an earlier launch left behind.
    @discardableResult func selectHike(route: [RouteCoordinate] = Fixture.ridgeRoute) throws -> Hike {
        let hike = try saveHike(route: route)
        defaults.set(hike.id.uuidString, forKey: SettingsKey.lastSelectedHikeID)
        return hike
    }

    /// A tracker as a launch builds one: from the defaults and the monitor's
    /// authorization as they stand, with no selection call.
    @discardableResult func launch(
        regionMonitor: (any TrailRegionMonitor)? = nil,
        widgetReload: TrailWidgetReload = .system
    ) -> BackgroundTrailTracker {
        let launched = BackgroundTrailTracker(
            container: context.container,
            monitor: monitor,
            regionMonitor: regionMonitor,
            defaults: defaults,
            widgetReload: widgetReload
        )
        tracker = launched
        return launched
    }
}
