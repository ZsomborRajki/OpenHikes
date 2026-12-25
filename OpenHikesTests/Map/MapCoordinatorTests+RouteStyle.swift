//
//  MapCoordinatorTests+RouteStyle.swift
//  OpenHikesTests
//
//  When the drawn line is styled again: for a change to any one of its tint,
//  width, pattern and border, and for nothing else.
//

import MapKit
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

/// One thing about a line that a hiker can change alone.
enum RouteStyleChange: CaseIterable {
    case border
    case pattern
    case tint
    case width

    @MainActor
    func make(to hike: Hike) {
        switch self {
        case .border: hike.routeBorderHex = "#FFFFFFFF"
        case .pattern: hike.routeLinePattern = .dashed
        case .tint: hike.tintHex = "#FF0000FF"
        case .width: hike.routeWidth = 9
        }
    }
}

extension MapCoordinatorTests {
    /// No style gives a line this width, so a line that has it has not been
    /// styled since it was set.
    private static let unstyledWidth: CGFloat = 99

    @Test(
        "a change to one part of the style restyles the line, and no change leaves it be",
        arguments: RouteStyleChange.allCases
    )
    func oneChangeRestylesTheLine(change: RouteStyleChange) async throws {
        let hike = Fixture.hike(in: try Fixture.modelContext())
        routeStyle.follow(hike)
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route(), base: .system(.standard))
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        let line = try #require(coordinator.routeOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? DirectionalPolylineRenderer)
        renderer.lineWidth = Self.unstyledWidth

        coordinator.observeRouteStyle(routeStyle, on: map)
        #expect(renderer.lineWidth == Self.unstyledWidth)

        let before = coordinator.drawnStyle
        change.make(to: hike)
        await settle(until: "the line to be styled again") {
            renderer.lineWidth == CGFloat(hike.routeWidth)
        }
        #expect(coordinator.drawnStyle != before)
        #expect(coordinator.drawnStyle == routeStyle.look)
    }
}
