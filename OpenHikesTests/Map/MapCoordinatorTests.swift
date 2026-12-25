//
//  MapCoordinatorTests.swift
//  OpenHikesTests
//
//  What the coordinator does to a real `MKMapView`, because the behavior worth
//  checking is MapKit's: which overlays are installed and in what order,
//  whether a redraw reuses them, and which renderer each one gets.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftUI
import Testing

@Suite("Map coordinator")
struct MapCoordinatorTests {
    private let highlight = RouteHighlight()
    private let walkHighlight = WalkHighlight()
    /// No provider, so it measures nothing.
    private let routeShading = RouteShading(provider: nil)
    /// Internal, as the properties below are, for the suite's extensions in
    /// the files beside this one.
    let recordingTrace = RecordingTrace()
    let sheetMetrics: SheetMetrics
    let mapController = MapController()
    let photoCapture = PhotoCaptureController()
    let photoPins = PhotoMapPinController()
    let placePins = TrailPlacePinController()
    /// No store: what is asked about is the map, and a draft that is not
    /// written down draws the same.
    let trailMaker = TrailDraftController()
    /// Whether the record button draws a live recording, set by hand.
    let recordingState = RecordingStateStub()
    /// Where the record button's tap lands.
    let openRequests = HikeOpenRequests()
    let recordingEntry: RecordingEntry
    let drawnRouteTap = DrawnRouteTap()
    let mapControls = MapControlModals()
    /// Held here as the app's model holds it: the map keeps no reference of
    /// its own.
    let routeTrim = RouteTrimPreview()
    let routeStyle = RouteStyle()
    /// A clock the test owns: `SheetMetrics` tells a resting sheet from a
    /// moving one by the gap between reports, which would otherwise depend on
    /// how long the assertions before it took.
    let clock = TestClock()
    let locationManager: LocationManager

    init() {
        locationManager = LocationManager()
        sheetMetrics = SheetMetrics(clock: clock.read)
        recordingEntry = RecordingEntry(
            isLive: { [recordingState] in recordingState.isLive },
            start: { [recordingState] _ in recordingState.isLive = true },
            openRequests: openRequests
        )
    }

    static let osm = provider(id: "osm_test")
    private static let other = provider(id: "other_test")

    /// A tile map no server has tiles of, so that nothing a map under test
    /// loads through the app's own cache leaves the device.
    private static func provider(id: String) -> TileProvider {
        TileProvider(
            id: id,
            name: id,
            summary: id,
            attribution: TileProvider.openStreetMap.attribution,
            systemStyle: nil,
            isDrawnFromVectorTiles: false
        )
    }

    /// MapKit puts a region through its own projection, so a center comes back
    /// close to what was asked for and not equal to it.
    static let centerTolerance = 0.001

    /// A parameter with a default is there for an extension that needs its
    /// own. The suite's `locationManager` wraps a real `CLLocationManager`,
    /// whose status is whatever the test host was granted, and its maker,
    /// places and shading have no source to ask.
    func mapView(
        route: DisplayedRoute? = nil,
        base: MapBase = .tiles(osm),
        showsHikingRoutes: Bool = false,
        // A stub's squares, never the server's.
        hikingRouteSquares: HikingRouteSquares? = nil,
        sidePanelInset: CGFloat = 0,
        community: CommunityBrowser = CommunityBrowser(transport: nil, blockList: .scratch()),
        searchCompleter: SearchCompleter = SearchCompleter(),
        locationManager: LocationManager? = nil,
        trailMaker: TrailDraftController? = nil,
        placePins: TrailPlacePinController? = nil,
        routeShading: RouteShading? = nil,
        libraryLines: LibraryLines? = nil,
        walk: TrailWalkSession? = nil
    ) -> MapView {
        MapView(
            locationManager: locationManager ?? self.locationManager,
            route: route,
            routeStyle: routeStyle,
            highlight: highlight,
            walkHighlight: walkHighlight,
            routeShading: routeShading ?? self.routeShading,
            recordingTrace: recordingTrace,
            sheetMetrics: sheetMetrics,
            base: base,
            showsHikingRoutes: showsHikingRoutes,
            hikingRouteSquares: hikingRouteSquares,
            mapController: mapController,
            drawnRouteTap: drawnRouteTap,
            mapControls: mapControls,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: placePins ?? self.placePins,
            trailMaker: trailMaker ?? self.trailMaker,
            recordingEntry: recordingEntry,
            community: community,
            searchCompleter: searchCompleter,
            libraryLines: libraryLines ?? LibraryLines(openRequests: openRequests),
            walk: walk,
            routeTrim: routeTrim,
            sidePanelInset: sidePanelInset
        )
    }

    static func route(
        _ id: UUID = UUID(),
        coordinates: [RouteCoordinate] = Fixture.ridgeRoute
    ) -> DisplayedRoute {
        DisplayedRoute(id: id, coordinates: Fixture.coordinates(coordinates))
    }

    /// With a size, so that the constraints and the visible rect mean
    /// something. Views under test are never in a window.
    func makeMap(_ view: MapView, _ coordinator: MapView.Coordinator) -> MKMapView {
        let map = view.makeMapView(coordinator)
        map.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        map.layoutIfNeeded()
        return map
    }

    /// Called from a `defer` in every test. A map built here is tracking the
    /// location, has tile loads in flight against the app's real cache, and
    /// holds its coordinator, about to deallocate, as a weak delegate. Left
    /// alone, each test would abandon all of that.
    ///
    /// Not in a suite `deinit`, which is not sure to run on the main actor,
    /// where every property here lives.
    func detach(_ map: MKMapView) {
        map.delegate = nil
        map.showsUserLocation = false
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
    }

    /// Lets the hop each observation re-registers through run. Name the effect
    /// whenever the test has one: see
    /// ``settleDelegateHop(until:sourceLocation:condition:)``.
    func settle(
        until description: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation,
        condition: (@MainActor () -> Bool)? = nil
    ) async {
        await settleDelegateHop(
            until: description,
            sourceLocation: sourceLocation,
            condition: condition
        )
    }
}

extension MapCoordinatorTests {
    // MARK: Registration

    @Test("building the map registers the coordinator and installs the tiles")
    func buildingRegistersEverything() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        #expect(map.delegate === coordinator, "no delegate means no renderers and no overlays drawn")
        #expect(map.showsUserLocation)

        let overlay = try #require(coordinator.tileOverlay)
        #expect(map.overlays.contains { $0 === overlay }, "the tile overlay is the base map")
        #expect(overlay.providerID == Self.osm.id)
        #expect(overlay.canReplaceMapContent, "otherwise Apple's map is drawn underneath")
        #expect(overlay.maximumZ == TileProvider.maximumZ)
        #expect(coordinator.appliedBase == .tiles(Self.osm), "what makes the next update a no-op")

        #if os(iOS)
        #expect(coordinator.trackingBottomConstraint != nil, "the sheet has nothing to push against otherwise")
        #endif
    }

    // MARK: Overlay churn

    /// A rebuilt overlay would lose every tile on screen, at every SwiftUI
    /// pass that reaches the map.
    @Test("an update that changes nothing keeps the same tile overlay")
    func repeatedUpdatesReuseTheTileOverlay() {
        let coordinator = MapView.Coordinator()
        let view = mapView()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        let installed = coordinator.tileOverlay

        view.update(map, coordinator)
        view.update(map, coordinator)

        #expect(coordinator.tileOverlay === installed, "the same source must not rebuild the overlay")
        #expect(map.overlays.filter { $0 is TileOverlay }.count == 1)
    }

    @Test("changing provider replaces the tile overlay rather than stacking it")
    func changingProviderSwapsTheOverlay() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let first = try #require(coordinator.tileOverlay)

        mapView(base: .tiles(Self.other)).update(map, coordinator)

        let second = try #require(coordinator.tileOverlay)
        #expect(second !== first)
        #expect(second.providerID == Self.other.id)
        #expect(map.overlays.filter { $0 is TileOverlay }.count == 1, "the previous provider must be removed")
        #expect(!map.overlays.contains { $0 === first })
    }

    /// Off, and not an empty one: an overlay that stayed would hide Apple's
    /// map and go on fetching and caching.
    @Test("selecting the system base map removes the tile overlay entirely")
    func systemBaseMapRemovesTheOverlay() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        let installed = try #require(coordinator.tileOverlay)

        mapView(base: .system(.standard)).update(map, coordinator)

        #expect(coordinator.tileOverlay == nil)
        #expect(map.overlays.isEmpty)
        #expect(!map.overlays.contains { $0 === installed })
    }

    @Test("returning to a tile source reinstalls the overlay under the route")
    func returningFromSystemBaseMapReinstallsTheOverlay() throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        mapView(route: Self.route(), base: .system(.standard)).update(map, coordinator)
        #expect(coordinator.tileOverlay == nil)

        let restored = mapView(route: Self.route(), base: .tiles(Self.other))
        restored.update(map, coordinator)

        let overlay = try #require(coordinator.tileOverlay)
        #expect(overlay.providerID == Self.other.id)
        #expect(map.overlays.filter { $0 is TileOverlay }.count == 1)
        #expect(map.overlays.first === overlay, "tiles must stay under the route line")
    }

    @Test("an update that changes nothing keeps the same route overlay")
    func repeatedUpdatesReuseTheRouteOverlay() throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }

        view.update(map, coordinator)
        let drawn = try #require(coordinator.routeOverlay)
        view.update(map, coordinator)

        #expect(coordinator.routeOverlay === drawn, "same selection, same line")
        #expect(map.overlays.filter { $0 is MKPolyline }.count == 1)
    }

    @Test("selecting a different hike replaces the route overlay")
    func newRouteReplacesTheOverlay() throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        mapView(route: Self.route()).update(map, coordinator)
        let first = try #require(coordinator.routeOverlay)

        mapView(route: Self.route(coordinates: Fixture.loopRoute)).update(map, coordinator)

        let second = try #require(coordinator.routeOverlay)
        #expect(second !== first)
        #expect(map.overlays.filter { $0 is MKPolyline }.count == 1, "the previous trail must be removed")
    }

    @Test("deselecting removes the route line")
    func clearingRouteRemovesTheOverlay() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(route: Self.route()), coordinator)
        defer { detach(map) }

        mapView(route: nil).update(map, coordinator)

        #expect(coordinator.routeOverlay == nil)
        #expect(!map.overlays.contains { $0 is MKPolyline })
    }

    /// MapKit still asks for a renderer for an `MKPolyline` of one coordinate.
    @Test("a hike with fewer than two points draws no line")
    func degenerateRouteDrawsNothing() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let singleCoord = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
        let single = DisplayedRoute(id: UUID(), coordinates: [singleCoord])
        mapView(route: single).update(map, coordinator)

        #expect(coordinator.routeOverlay == nil)
        #expect(!map.overlays.contains { $0 is MKPolyline })
    }

    // MARK: Renderers

    @Test("each overlay gets the renderer it needs")
    func renderersMatchTheirOverlays() throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        let tiles = try #require(coordinator.tileOverlay)
        #expect(coordinator.mapView(map, rendererFor: tiles) is CachingTileOverlayRenderer)

        let line = try #require(coordinator.routeOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? DirectionalPolylineRenderer)
        #expect(renderer.lineWidth == CGFloat(coordinator.drawnStyle.width), "the line is drawn in the current style")
        #expect(coordinator.routeRenderer === renderer, "kept, so a colour drag can recolour it in place")
    }

    @Test("a live recording rebuilds only its bounded tail")
    func recordingTraceUsesChunkedOverlays() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        for step in 0..<RecordingTrace.chunkSize {
            recordingTrace.append(
                CLLocationCoordinate2D(
                    latitude: 47.63 + Double(step) * 0.00001,
                    longitude: 12.86
                )
            )
        }
        await settle()

        #expect(coordinator.recordingChunkOverlays.count == 1)
        let committed = try #require(coordinator.recordingChunkOverlays.first)
        #expect(committed.pointCount == RecordingTrace.chunkSize)
        #expect(coordinator.recordingTailOverlay == nil)

        recordingTrace.append(
            CLLocationCoordinate2D(latitude: 47.64, longitude: 12.86)
        )
        await settle()

        #expect(coordinator.recordingChunkOverlays.first === committed)
        let tail = try #require(coordinator.recordingTailOverlay)
        #expect(tail.pointCount == 2)
        #expect(
            coordinator.mapView(map, rendererFor: tail)
                is MKPolylineRenderer
        )
        #expect(
            !(coordinator.mapView(map, rendererFor: tail)
                is DirectionalPolylineRenderer)
        )
    }

    // MARK: Route style

    @Test("a style change restyles the line in place")
    func styleChangeReusesTheRenderer() async throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        let line = try #require(coordinator.routeOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? DirectionalPolylineRenderer)

        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.tintHex = "#FF0000FF"
            hike.routeWidth = 9
            hike.routeBorderHex = "#FFFFFFFF"
        }
        let unfollowed = renderer.borderColor
        #expect(unfollowed?.alpha == 1, "a line drawn before any hike is followed has the default border")
        routeStyle.follow(hike)
        await settle()

        #expect(coordinator.drawnStyle.width == 9)
        #expect(renderer.lineWidth == 9, "the drawn line, not just the coordinator's copy of the number")
        #expect(
            renderer.borderColor?.alpha == 1 && renderer.borderColor != unfollowed,
            "the border is drawn by the renderer, so the hike's white has to be on it"
        )
        #expect(coordinator.routeOverlay === line, "restyling must not rebuild the line")
    }

    /// Dashes are a stroke property of the renderer. The chevrons it draws
    /// itself, so it has to know its pattern.
    @Test("a line pattern reaches the live renderer as stroke properties")
    func patternChangeRestylesTheLine() async throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        let line = try #require(coordinator.routeOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? DirectionalPolylineRenderer)
        #expect(renderer.lineDashPattern == nil, "the default line is unbroken")
        #expect(renderer.pattern == .directional)

        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.routeWidth = 6
            hike.routeLinePattern = .dashed
        }
        routeStyle.follow(hike)
        await settle()

        #expect(coordinator.drawnStyle.pattern == .dashed)
        #expect(renderer.pattern == .dashed)
        #expect(renderer.lineCap == .butt, "round caps would grow each dash into its own gap")
        let dash = try #require(renderer.lineDashPattern).map(\.doubleValue)
        #expect(dash == RouteLinePattern.dashed.dashLengths(forWidth: 6))
        #expect(coordinator.routeOverlay === line, "restyling must not rebuild the line")

        // Back to an unbroken line, with no dashes left on the renderer.
        hike.routeLinePattern = .solid
        await settle()
        #expect(renderer.lineDashPattern == nil)
        #expect(renderer.pattern == .solid)
    }

    /// `MKPolylineRenderer` cannot draw no line, so the subclass skips its own
    /// stroke.
    @Test("the arrowheads pattern tells the renderer to skip the line")
    func arrowheadsPatternSkipsTheLine() async throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        let line = try #require(coordinator.routeOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? DirectionalPolylineRenderer)

        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.routeLinePattern = .arrowheads }
        routeStyle.follow(hike)
        await settle()

        #expect(renderer.pattern.drawsLine == false)
        #expect(renderer.pattern.drawsChevrons)
    }

    /// Selecting a hike and drawing its line are two events, and the pattern
    /// arrives with the first.
    @Test("a line drawn after the style changed is drawn in it")
    func rendererAdoptsTheCurrentPattern() async throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }

        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.routeWidth = 5
            hike.routeLinePattern = .dotted
        }
        routeStyle.follow(hike)
        view.update(map, coordinator)
        await settle()

        let line = try #require(coordinator.routeOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? DirectionalPolylineRenderer)
        #expect(renderer.pattern == .dotted)
        #expect(renderer.lineCap == .round, "a dot is a near-zero dash rounded off by its cap")
        let dash = try #require(renderer.lineDashPattern).map(\.doubleValue)
        #expect(dash == RouteLinePattern.dotted.dashLengths(forWidth: 5))
    }

    @Test("a per-hike pattern doesn't reach the recording trace")
    func recordingTraceIgnoresThePattern() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { $0.routeLinePattern = .arrowheads }
        routeStyle.follow(hike)
        await settle()

        recordingTrace.append(CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86))
        recordingTrace.append(CLLocationCoordinate2D(latitude: 47.64, longitude: 12.86))
        await settle()

        let tail = try #require(coordinator.recordingTailOverlay)
        let renderer = try #require(coordinator.mapView(map, rendererFor: tail) as? MKPolylineRenderer)
        #expect(!(renderer is DirectionalPolylineRenderer))
        #expect(renderer.lineWidth == 4)
        #expect(renderer.lineDashPattern == [10, 6])
        // Outlined like a hike's line, so it reads against any basemap.
        let bordered = try #require(renderer as? BorderedPolylineRenderer)
        #expect(bordered.borderColor == MapView.Coordinator.defaultBorderColor)
    }

    // MARK: Fitting

    @Test("fitting the route puts all of it on screen")
    func fitContainsTheWholeRoute() throws {
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route())
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)

        coordinator.fitToCurrentRoute(map, animated: false)

        let polyline = try #require(coordinator.routeOverlay)
        // Containment: a viewport that merely overlaps the trail is the
        // failure.
        #expect(
            map.visibleMapRect.contains(polyline.boundingMapRect),
            "the trail is what the map was asked to frame, all of it"
        )
    }

    // MARK: Highlight

    @Test("scrubbing moves one annotation rather than replacing it")
    func highlightMovesInPlace() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(route: Self.route()), coordinator)
        defer { detach(map) }

        highlight.move(to: CLLocationCoordinate2D(latitude: 37.3320, longitude: -122.0300))
        await settle()
        let annotation = try #require(coordinator.highlightAnnotation)
        #expect(map.annotations.contains { $0 === annotation })

        highlight.move(to: CLLocationCoordinate2D(latitude: 37.3360, longitude: -122.0300))
        await settle()
        #expect(coordinator.highlightAnnotation === annotation, "the same dot, moved")
        #expect(annotation.coordinate.latitude.isApproximatelyEqual(to: 37.3360, absoluteTolerance: 1e-9))
        #expect(map.annotations.filter { $0 is MKPointAnnotation }.count == 1)
    }

    @Test("ending a scrub removes the dot")
    func clearingHighlightRemovesTheAnnotation() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(route: Self.route()), coordinator)
        defer { detach(map) }

        highlight.move(to: CLLocationCoordinate2D(latitude: 37.3320, longitude: -122.0300))
        await settle()
        try #require(coordinator.highlightAnnotation != nil)

        highlight.move(to: nil)
        await settle()

        #expect(coordinator.highlightAnnotation == nil)
        #expect(!map.annotations.contains { $0 is MKPointAnnotation })
    }

    @Test("the highlight dot is drawn in the current route tint")
    func highlightUsesTheRouteTint() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(route: Self.route()), coordinator)
        defer { detach(map) }
        coordinator.drawnStyle.tint = .red

        highlight.move(to: CLLocationCoordinate2D(latitude: 37.3320, longitude: -122.0300))
        await settle()
        let annotation = try #require(coordinator.highlightAnnotation)

        let view = try #require(coordinator.mapView(map, viewFor: annotation))
        #expect(view.canShowCallout == false)
        #if canImport(UIKit)
        let expected = UIColor(Color.red).withAlphaComponent(1).cgColor
        #expect(view.layer.backgroundColor == expected)
        #endif
    }

    /// MapKit's own callout for the blue dot takes the "Me" contact's photo
    /// out of Contacts, so the dot is deselected the moment it is selected.
    @Test("the user-location dot gets no annotation view and no callout")
    func userLocationIsLeftToMapKit() {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }

        #expect(coordinator.mapView(map, viewFor: map.userLocation) == nil, "MapKit draws its own")
    }
}
