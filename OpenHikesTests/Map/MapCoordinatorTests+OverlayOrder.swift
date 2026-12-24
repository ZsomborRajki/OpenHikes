//
//  MapCoordinatorTests+OverlayOrder.swift
//  OpenHikesTests
//
//  The order the map's overlays lie in, whichever reaches it first: see
//  `MapOverlayStack.swift`. Read off the `MKMapView` itself, where an overlay
//  is known by what the coordinator holds and not by the place it was given.
//

import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

#if os(iOS)
extension MapCoordinatorTests {
    /// What reaches the map by itself.
    nonisolated enum Arrival {
        case countries
        case hikingRoutes
        case library
        case preview
        case route
        case sharedHikes
        case tiles

        /// The overlays it brings, bottom first.
        var names: [String] {
            switch self {
            case .countries: ["AT", "SI"]
            case .hikingRoutes: ["hiking routes"]
            case .library: ["library"]
            case .preview: ["previewed"]
            case .route: ["route"]
            case .sharedHikes: ["ridge", "summit"]
            case .tiles: ["tiles"]
            }
        }
    }

    nonisolated private static let groundUp: [Arrival] = [
        .tiles, .hikingRoutes, .countries, .sharedHikes, .library, .preview, .route,
    ]

    nonisolated private static let arrivalOrders: [[Arrival]] = [
        groundUp,
        groundUp.reversed(),
        // *Offline Maps* open before anything else, and opened over everything.
        [.countries, .route, .sharedHikes, .preview, .library, .hikingRoutes, .tiles],
        [.library, .preview, .tiles, .route, .sharedHikes, .hikingRoutes, .countries],
    ]

    /// The names of `arrivals`' overlays in the map's order.
    private static func names(of arrivals: [Arrival]) -> [String] {
        groundUp.filter(arrivals.contains).flatMap(\.names)
    }

    /// Apple's map with nothing on it.
    private func overlayStage() throws -> OverlayStage {
        let library = try LibraryLinesStage()
        let outlines = OfflineCountryOutlines()
        var view = mapView(base: .system(.standard))
        view.countryOutlines = outlines
        let coordinator = MapView.Coordinator()
        return OverlayStage(
            view: view,
            map: makeMap(view, coordinator),
            coordinator: coordinator,
            outlines: outlines,
            library: library
        )
    }

    @Test(
        "a line that lands while Offline Maps is up goes over its outlines",
        arguments: [Arrival.sharedHikes, .library, .preview, .route]
    )
    func aLineLandsOverTheOutlines(line: Arrival) async throws {
        let stage = try overlayStage()
        defer { detach(stage.map) }
        for arrival in [.tiles, .countries, line] { try await stage.bring(arrival) }

        #expect(stage.names == Self.names(of: [.tiles, .countries, line]))
    }

    @Test("the overlays lie in one order, whatever order they arrive in", arguments: arrivalOrders)
    func theOrderIsNotTheArrivals(arrivals: [Arrival]) async throws {
        let stage = try overlayStage()
        defer { detach(stage.map) }
        for arrival in arrivals { try await stage.bring(arrival) }

        #expect(stage.names == Self.names(of: arrivals))
    }

    @Test("what lies under the lines goes back under them, and moves none of them")
    func theGroundIsReplacedUnderTheLines() async throws {
        let stage = try overlayStage()
        defer { detach(stage.map) }
        for arrival in Self.groundUp { try await stage.bring(arrival) }
        let lines = stage.lines

        for replaced in [Arrival.tiles, .hikingRoutes, .countries] {
            await stage.take(replaced)
            #expect(stage.names == Self.names(of: Self.groundUp.filter { $0 != replaced }))
            try await stage.bring(replaced)
            #expect(stage.names == Self.names(of: Self.groundUp))
        }
        #expect(stage.lines == lines, "the same overlays, none of them put on again")
    }

    /// Where there are no tiles for the line to go above.
    @Test("over Apple's map, a hike selected during a recording goes under the live line")
    func theSelectedHikeGoesUnderTheRecording() async throws {
        let stage = try overlayStage()
        defer { detach(stage.map) }
        for coordinate in Fixture.coordinates(Fixture.ridgeRoute).prefix(2) { recordingTrace.append(coordinate) }
        await settle(until: "the recording is drawn") { stage.names == ["recording"] }

        try await stage.bring(.route)

        #expect(stage.names == ["route", "recording"])
    }

    @Test("a stretch both paused and inferred shows the pause, however many others are inferred")
    func aPauseIsOverEveryInferredStretch() throws {
        let stage = try overlayStage()
        defer { detach(stage.map) }
        let line = Fixture.coordinates(Fixture.ridgeRoute)
        let paused = Array(line[0...1])

        stage.select(DisplayedRoute(
            id: UUID(),
            coordinates: line,
            inferredSegments: [paused, Array(line[2...3])],
            pausedSegments: [paused]
        ))

        #expect(stage.names == ["route", "inferred", "inferred", "paused"])
    }
}

/// A map, and each thing that goes on it, put on by itself.
@MainActor
private final class OverlayStage {
    let map: MKMapView
    private let coordinator: MapView.Coordinator
    private var view: MapView
    private let outlines: OfflineCountryOutlines
    private var outlinesToken = 0
    private let library: LibraryLinesStage
    private var shared: [CommunityRouteLine] = []

    /// Every overlay by name, bottom first.
    var names: [String] {
        map.overlays(in: .aboveLabels).map { name(of: $0) }
    }

    /// Every line's overlay, bottom first.
    var lines: [ObjectIdentifier] {
        map.overlays(in: .aboveLabels)
            .filter { $0 is MKPolyline || $0 is LibraryLinesOverlay }
            .map(ObjectIdentifier.init)
    }

    init(
        view: MapView,
        map: MKMapView,
        coordinator: MapView.Coordinator,
        outlines: OfflineCountryOutlines,
        library: LibraryLinesStage
    ) {
        self.view = view
        self.map = map
        self.coordinator = coordinator
        self.outlines = outlines
        self.library = library
    }

    func bring(_ arrival: MapCoordinatorTests.Arrival) async throws {
        switch arrival {
        case .countries:
            outlinesToken = outlines.attach { _ in /* nothing chosen here */ }
            let countries = [
                OfflineCountryFixture.northernCountry(bytes: Data("AT".utf8)),
                OfflineCountryFixture.country(bytes: Data("SI".utf8), id: "SI"),
            ]
            outlines.show(countries, installed: ["SI"], selected: nil, token: outlinesToken)
            await settleDelegateHop(until: "the outlines are drawn") {
                self.coordinator.countryOutlineMap.polygons.count == countries.count
            }
        case .hikingRoutes:
            view.tileLayer = MapCoordinatorTests.routesLayer
            view.hikingRouteSquares = MapCoordinatorTests.routeSquares
            view.update(map, coordinator)
        case .library:
            try await bringTheLibrary()
        case .preview:
            show([line(of: "previewed", isPreviewed: true)])
        case .route:
            select(MapCoordinatorTests.route())
        case .sharedHikes:
            show([line(of: "ridge"), line(of: "summit")])
        case .tiles:
            view.base = .tiles(MapCoordinatorTests.osm)
            view.update(map, coordinator)
        }
    }

    /// Takes away one of the three a hiker can switch.
    func take(_ arrival: MapCoordinatorTests.Arrival) async {
        switch arrival {
        case .countries:
            outlines.detach(token: outlinesToken)
            await settleDelegateHop(until: "the outlines are gone") {
                self.coordinator.countryOutlineMap.polygons.isEmpty
            }
        case .hikingRoutes:
            view.tileLayer = nil
            view.update(map, coordinator)
        case .tiles:
            view.base = .system(.standard)
            view.update(map, coordinator)
        case .library, .preview, .route, .sharedHikes:
            Issue.record("\(arrival) is not a switch")
        }
    }

    func select(_ route: DisplayedRoute) {
        view.route = route
        view.update(map, coordinator)
    }

    private func bringTheLibrary() async throws {
        _ = Fixture.hike(in: library.container.mainContext)
        try library.container.mainContext.save()
        library.start()
        await settleDelegateHop(until: "the library's line is read") { !self.library.library.lines.isEmpty }
        library.stop()
        coordinator.observeLibraryLines(library.library, recording: view.recordingEntry, on: map)
    }

    private func show(_ lines: [CommunityRouteLine]) {
        shared += lines
        coordinator.applyCommunityRoutes(shared, on: map)
    }

    private func line(of id: String, isPreviewed: Bool = false) -> CommunityRouteLine {
        CommunityRouteLine(listing: .stub(id: id), coordinates: Fixture.ridgeRoute, isPreviewed: isPreviewed)
    }

    private func name(of overlay: any MKOverlay) -> String {
        switch overlay {
        case is TileOverlay: "tiles"
        case is HikingRoutesOverlay: "hiking routes"
        case is LibraryLinesOverlay: "library"
        case let area as OfflineCountryPolygon: area.countryID
        default: name(ofLine: overlay)
        }
    }

    private func name(ofLine overlay: any MKOverlay) -> String {
        if let hike = coordinator.communityRoutes.first(where: { $0.polyline === overlay }) { return hike.line.id }
        if overlay === coordinator.routeOverlay { return "route" }
        if coordinator.inferredRouteOverlays.contains(where: { $0 === overlay }) { return "inferred" }
        if coordinator.pausedRouteOverlays.contains(where: { $0 === overlay }) { return "paused" }
        if coordinator.recordingTailOverlays.contains(where: { $0 === overlay }) { return "recording" }
        return "unknown"
    }
}
#endif
