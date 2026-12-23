//
//  MapView.swift
//  OpenHikes
//
//  A full-screen MKMapView that renders raster tiles from the selected
//  provider — or, when the selection is one of MapKit's own maps, that map
//  with no overlay at all — and shows the user's location.
//

import MapKit
import os
import SwiftUI

#if os(macOS)
typealias MapViewRepresentable = NSViewRepresentable
#else
typealias MapViewRepresentable = UIViewRepresentable
#endif

struct MapView: MapViewRepresentable, Equatable {
    private static let logger = Logger(subsystem: "OpenHikes", category: "MapView")

    /// The `tileSourceKey` of one of MapKit's own maps. A key rather than `nil`,
    /// which is "nothing applied yet", or the first update pass would remove an
    /// overlay it never added.
    private static func systemBaseMapKey(_ style: SystemMapStyle) -> String {
        "system-base-map|\(style.rawValue)"
    }

    // The reference types below are observed by the coordinator and never read
    // by SwiftUI, so what they publish re-renders no view. Where one can be
    // `nil`, that is a suite that is not about it.

    /// The user's live location. The map centers on its first fix, once: see
    /// ``Coordinator/observeLocation(_:on:)``.
    var locationManager: LocationManager

    /// The route to draw and fit the map to. Geometry only: ``routeStyle`` says
    /// how it looks.
    var route: DisplayedRoute?

    /// The drawn route's tint, width, line pattern and border.
    var routeStyle: RouteStyle

    /// The marker the elevation chart's scrub moves.
    var highlight: RouteHighlight

    /// The stretches a finished walk covered, for the Walk Summary's *Show on
    /// Map*.
    var walkHighlight: WalkHighlight

    /// The selected hike's line colors.
    var routeShading: RouteShading

    /// The growing recorded track.
    var recordingTrace: RecordingTrace

    /// Where the sheet's top edge is, which the row of controls rides.
    var sheetMetrics: SheetMetrics

    /// What is drawn under everything else: a tile source, or one of MapKit's
    /// own maps. Changed on the same `MKMapView` either way.
    var base: MapBase

    /// The hiking routes over that map, Apple's included, and beneath every
    /// line, or `nil` while they are switched off.
    var tileLayer: TileLayer?

    /// Where the layer's squares come from, or `nil` for a launch that may
    /// fetch none, which is every suite.
    var hikingRouteSquares: HikingRouteSquares?

    /// The camera moves the screens ask for.
    var mapController: MapController

    /// Where a tap on the drawn route goes. Told, never observed, as every
    /// "where a tap goes" below is.
    var drawnRouteTap: DrawnRouteTap

    /// Where a tap on the refused "my location" button goes. Which of the two
    /// buttons is up is read from ``locationManager``.
    var locationAccessPrompt: LocationAccessPrompt

    /// Where a tap on the map-modes button goes.
    var mapModes: MapModesPresentation

    /// Whether a photo can be taken right now, and the requests the camera pill
    /// raises.
    var photoCapture: PhotoCaptureController

    /// Where the open hike's photos were taken.
    var photoPins: PhotoMapPinController
    /// The open hike's marked places.
    var placePins: TrailPlacePinController

    /// Whether a trail can be made right now, and the line being drawn if one
    /// is.
    var trailMaker: TrailDraftController

    /// Whether a recording is live, which turns the record button red, and the
    /// request that button raises.
    var recordingEntry: RecordingEntry
    /// The recording's or the walk's controls, at the foot of the leading
    /// column while their own screen is not in front.
    var activityCapsule: MapActivityCapsule?

    /// Told where the map came to rest, which asks nothing of the network: see
    /// ``CommunityBrowser/regionDidSettle(_:)``. Also read for the shared hikes'
    /// pins and lines.
    var community: CommunityBrowser

    /// Told where the map came to rest, so the search field is answered near
    /// the map.
    var searchCompleter: SearchCompleter

    /// Every other hike in the library, drawn faded beneath the selected one.
    var libraryLines: LibraryLines

    /// The walk under way, whose time left stands on its line.
    var walk: TrailWalkSession?
    /// The junction warnings, whose button is up while a walk is under way.
    var junctionGuide: JunctionGuide?
    /// *Offline Maps*' country outlines.
    var countryOutlines: OfflineCountryOutlines?
    /// The trim *Edit Route* has under way.
    var routeTrim: RouteTrimPreview?
    /// Told when the map turns to follow the hiker, which makes them what the
    /// weather badge is about.
    var weatherFocus: WeatherFocus?

    /// How far ``MapSidePanel`` reaches in from the leading edge, or zero where
    /// the sheet is up instead.
    ///
    /// Passed down because `MKMapView.safeAreaInsets` comes from the window,
    /// which knows nothing of a panel SwiftUI drew, and spent on a layout guide
    /// because `additionalSafeAreaInsets` belongs to `UIViewController`. Compared
    /// by value in `==`.
    var sidePanelInset: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Internal, with ``update(_:_:)``, so a suite can drive the two entry points
    /// SwiftUI drives.
    func makeMapView(_ coordinator: Coordinator) -> MKMapView {
        // Once per map. If this repeats, something upstream is churning the
        // representable's identity, which throws away all of MapKit's state.
        let mapView = MKMapView()
        mapView.delegate = coordinator
        mapView.showsUserLocation = true
        // Which points of interest are shown is the configuration's, installed
        // by `applyTileSource(to:_:)`: a new configuration replaces the filter.
        //
        // Every `observe…` below re-arms itself and is started from here alone:
        // none can be cancelled, so starting one again would do each change's
        // work twice. Each also applies what is there already on this first
        // pass, because a map can be built with a selection, a recording or a
        // refused location already in place and no change coming to say so.
        coordinator.observeHighlight(highlight, on: mapView)
        coordinator.observeWalkHighlight(walkHighlight, on: mapView)
        coordinator.observeRecordingTrace(recordingTrace, on: mapView)
        coordinator.observeSheetMetrics(sheetMetrics, on: mapView)
        coordinator.observeMapController(mapController, on: mapView)
        coordinator.observeRouteStyle(routeStyle, on: mapView)
        coordinator.observeRouteShading(routeShading, on: mapView)
        coordinator.observePhotoPins(photoPins, on: mapView)
        coordinator.observeHikePlaces(placePins, on: mapView)
        #if os(iOS)
        coordinator.observeTrailDraftTint(on: mapView)
        #endif
        coordinator.observeLineOutlines(on: mapView)
        coordinator.community = community
        coordinator.searchCompleter = searchCompleter
        coordinator.drawnRouteTap = drawnRouteTap
        coordinator.locationAccessPrompt = locationAccessPrompt
        coordinator.weatherFocus = weatherFocus
        coordinator.observeCommunityPins(community, on: mapView)
        coordinator.observeCommunityPhotoPins(community, on: mapView)
        coordinator.observeCommunityRoutes(community, on: mapView)
        coordinator.observeLibraryLines(libraryLines, recording: recordingEntry, on: mapView)
        if let walk { coordinator.observeWalkTimeLeft(walk, on: mapView) }
        #if canImport(UIKit)
        coordinator.installRouteTap(on: mapView)
        // The press that moves a waypoint begins only over the maker's own
        // pins, and the one that drops a pin everywhere else.
        coordinator.installTrailDraftDrag(on: mapView)
        coordinator.installTrailDraftPinDrop(on: mapView)
        #endif

        applyTileSource(to: mapView, coordinator)
        applyTileLayer(to: mapView, coordinator)

        addControls(to: mapView, coordinator)

        // After `addControls`, because most of these show or hide a control:
        // the first pass needs the view to exist, or the control keeps the
        // state it was built in until the next change.
        coordinator.observePhotoControls(photoCapture)
        coordinator.observeTrailDraftControls(trailMaker, recording: recordingEntry)
        if let activityCapsule { coordinator.observeActivityCapsule(activityCapsule) }
        coordinator.observeTrailDraft(trailMaker, on: mapView)
        #if os(iOS)
        coordinator.observeTrailDraftTracing(trailMaker, on: mapView)
        #endif
        coordinator.observeTrailDraftShading(trailMaker, coloring: routeShading, on: mapView)
        #if canImport(UIKit)
        coordinator.observeLocationAccess(locationManager, on: mapView)
        #endif
        coordinator.observeAreaSearch(community)
        coordinator.observeTrailPointSearch(trailMaker)
        coordinator.observePlacesAround(placePins.around, on: mapView)
        #if os(iOS)
        if let junctionGuide { coordinator.observeJunctionGuide(junctionGuide) }
        if let countryOutlines { coordinator.observeCountryOutlines(countryOutlines, on: mapView) }
        #endif
        if let routeTrim { coordinator.observeRouteTrim(routeTrim, on: mapView) }

        return mapView
    }

    /// Rebuilds the tile overlay when the selected provider changes, or removes
    /// it for one of MapKit's own maps, whose configuration it applies instead.
    /// No-op while the same base is installed.
    private func applyTileSource(to mapView: MKMapView, _ coordinator: Coordinator) {
        let tileSource = base.tileSource
        let key = switch base {
        case let .tiles(source): "\(source.providerID)|\(source.urlTemplate)|\(source.maximumZ)"
        case let .system(style): Self.systemBaseMapKey(style)
        }
        guard coordinator.tileSourceKey != key else { return }
        coordinator.tileSourceKey = key
        // Apple's labels are only tappable where they are drawn.
        defer { coordinator.refreshTrailDraftFeatureSelection(on: mapView) }

        #if os(iOS)
        // The chrome follows the map, not the interface: tiles look the same at
        // every hour, and in dark mode the tracking button's white arrow came
        // to 2.25:1 over light ones, against 17.5:1 with the light appearance
        // forced. ``MapChrome`` says which map takes which.
        mapView.overrideUserInterfaceStyle = base.chrome.interfaceStyle
        #endif

        // Before the early return below: MapKit credits its own maps, so the
        // line has to go, and the pill above it has to close the gap.
        #if os(iOS)
        coordinator.attributionView?.update(with: drawnAttribution)
        coordinator.applyCreditLineClearance()
        #endif

        if let existing = coordinator.tileOverlay {
            mapView.removeOverlay(existing)
            coordinator.tileOverlay = nil
            // Apple's map draws no tiles to let the memory tier's ceiling down,
            // and the next overlay measures its own.
            existing.cache.forgetDrawnTiles()
        }

        // Set on this map, never on a new `MKMapView`, which would lose the
        // camera, every overlay and every observation.
        coordinator.tilesOnTerrain = SystemMapStyle.tilesDrawOnTerrain(atPitch: mapView.camera.pitch)
        mapView.preferredConfiguration = switch base {
        case let .system(style): style.configuration
        case .tiles: SystemMapStyle.underTiles(onTerrain: coordinator.tilesOnTerrain)
        }

        // `canReplaceMapContent` is what hides Apple's map, so leaving the
        // overlay off shows it, and no tile is asked for or saved.
        guard let tileSource else {
            #if DEBUG
            Self.logger.debug("Removed tile overlay; drawing the system base map")
            #endif
            return
        }

        let overlay = TileOverlay(providerID: tileSource.providerID, urlTemplate: tileSource.urlTemplate)
        // Set before MapKit has the overlay, and never touched afterwards.
        overlay.canReplaceMapContent = true
        overlay.maximumZ = tileSource.maximumZ
        // Below the route line, which is also added at `.aboveLabels`.
        mapView.insertOverlay(overlay, at: 0, level: .aboveLabels)
        coordinator.tileOverlay = overlay
        #if DEBUG
        Self.logger.debug("Installed tile overlay for \(key, privacy: .public)")
        #endif
    }

    /// Turns on the compass and the scale, and adds the controls that have no
    /// flag on iOS as subviews.
    private func addControls(to mapView: MKMapView, _ coordinator: Coordinator) {
        mapView.showsCompass = true
        mapView.showsScale = true

        #if os(macOS)
        mapView.showsZoomControls = true
        mapView.showsPitchControl = true
        #elseif os(iOS)
        let glass = makeTrackingPill(for: mapView, coordinator)
        mapView.addSubview(glass)
        coordinator.trackingButton = glass

        let initialTrackingButtonY: CGFloat = 400
        // The constant is a global Y, which the sheet drives as it is dragged:
        // the map ignores the safe area, so its top is the screen's.
        let bottom = glass.bottomAnchor.constraint(equalTo: mapView.topAnchor, constant: initialTrackingButtonY)
        coordinator.trackingBottomConstraint = bottom

        let guide = makeControlsGuide(in: mapView, coordinator)
        // Against the safe area, until the map says the system keeps a column
        // beyond it: see `MapTrailingBarColumn.swift`.
        coordinator.trackingPillPlacement = TrackingPillPlacement(of: glass, on: mapView, alignedTo: guide)
        bottom.isActive = true
        addFlattenButton(to: mapView, coordinator, above: glass)

        // The order is the constraints': the pills stand on the credit line and
        // on the capsule, and the junction button on whichever of the three
        // after them is up.
        addAttribution(to: mapView, coordinator, alignedTo: guide)
        if let activityCapsule {
            addActivityCapsule(activityCapsule, to: mapView, coordinator, alignedTo: guide, beside: glass)
        }
        addPhotoControls(to: mapView, coordinator, alignedTo: guide)
        addTrailDraftControls(to: mapView, coordinator, alignedTo: guide)
        addAreaSearchControl(to: mapView, coordinator, alignedTo: guide)
        addTrailPointSearchControl(to: mapView, coordinator, alignedTo: guide)
        addPlacesAroundSearchControl(to: mapView, coordinator, alignedTo: guide)
        addTraceButton(to: mapView, coordinator, alignedTo: guide)
        addJunctionButton(to: mapView, coordinator, alignedTo: guide)
        // Replaces the placeholders with real positions as soon as the map has
        // a height, and again whenever that height changes.
        coordinator.applySheetTop(on: mapView)
        addLayoutObserver(to: mapView, coordinator)
        #endif
    }

    #if os(iOS)

    /// The credit line, at the foot of the leading column, just above the
    /// sheet. It stays on the map rather than in the sheet, as the providers'
    /// terms require: see ``MapAttributionView``.
    ///
    /// Its bottom is the one number the sheet drives, through
    /// ``Coordinator/applySheetTop(on:)``, and the rest of the column is
    /// constrained to it, so a credit that wraps or grows with the text size
    /// needs no arithmetic.
    private func addAttribution(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let attribution = MapAttributionView()
        attribution.translatesAutoresizingMaskIntoConstraints = false
        mapView.addSubview(attribution)
        coordinator.attributionView = attribution

        let initialAttributionY: CGFloat = 400
        // A placeholder until `applySheetTop(on:)` has a height to measure
        // against.
        let bottom = attribution.bottomAnchor.constraint(
            equalTo: mapView.topAnchor,
            constant: initialAttributionY
        )
        coordinator.attributionBottomConstraint = bottom

        NSLayoutConstraint.activate([
            bottom,
            // The guide rather than the map: in landscape the map's edge is
            // under the notch and behind the side panel.
            attribution.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: Self.controlInset
            ),
            // A ceiling rather than a width: a provider that names three
            // parties must wrap inside the map rather than run off it.
            attribution.trailingAnchor.constraint(
                lessThanOrEqualTo: guide.trailingAnchor,
                constant: -Self.controlInset
            ),
        ])
        attribution.update(with: drawnAttribution)
    }
    #endif

    #if os(iOS)
    /// The camera pill, directly above the credit line and constrained to it, or
    /// to where the line's bottom would be when nothing is credited: a hidden
    /// view still takes part in Auto Layout. See ``CreditLineClearance``.
    private func addPhotoControls(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let controls = MapPhotoControlsView(
            onCamera: { [photoCapture] in photoCapture.requestCamera() },
            onLibrary: { [photoCapture] in photoCapture.requestLibrary() },
            onAddPlace: { [photoCapture] in photoCapture.requestPlace() }
        )
        // Hidden until `observePhotoControls` has said whether there is
        // anything to photograph.
        coordinator.photoControlsClearance = placeInCreditLineSlot(
            controls,
            on: mapView,
            coordinator,
            alignedTo: guide
        )
        coordinator.photoControls = controls
        coordinator.applyCreditLineClearance()
    }
    #endif

    /// How far the map's floating controls sit in from its safe area, MapKit's
    /// own compass and scale included.
    static let controlInset: CGFloat = 12

    #if os(iOS)
    /// The gap between the pill in the leading-edge slot and the credit line
    /// under it, wide enough that a thumb reaching for the record button does not
    /// land on a credit.
    static let creditLineSpacing: CGFloat = 8
    #endif

    /// Draws the current route, if any. No-op while the same line is shown.
    ///
    /// The same line, not only the same hike: *Edit Route*, filled heights and
    /// mirroring all replace a hike's line under its id, and the polyline, the
    /// cut at its pauses and its colored stretches must all follow. Only a new
    /// hike is fitted to, because a new line for the one on screen can arrive
    /// from another device mid-pan.
    private func updateRoute(_ mapView: MKMapView, _ coordinator: Coordinator) {
        let isNewHike = coordinator.routeID != route?.id
        guard isNewHike || coordinator.routeRevision != route?.revision else { return }
        coordinator.routeID = route?.id
        coordinator.routeRevision = route?.revision
        // Both follow the selection, and both are asked on every way out below,
        // a route taken away included: the library draws every hike but this
        // one, and the time left stands on the walked hike's line alone.
        coordinator.applyLibraryLines(on: mapView)
        coordinator.applyWalkTimeLeft(on: mapView)

        if let existing = coordinator.routeOverlay {
            mapView.removeOverlay(existing)
            coordinator.routeOverlay = nil
            coordinator.cutRoute(nil)
        }
        if !coordinator.inferredRouteOverlays.isEmpty {
            mapView.removeOverlays(coordinator.inferredRouteOverlays)
            coordinator.inferredRouteOverlays = []
        }
        if !coordinator.pausedRouteOverlays.isEmpty {
            mapView.removeOverlays(coordinator.pausedRouteOverlays)
            coordinator.pausedRouteOverlays = []
        }
        if !isNewHike {
            // The stretches kept may be measured along the line just taken off.
            // Asked again, the shading hands over only those that fit the new one.
            coordinator.applyRouteShading(routeShading)
        }

        guard let route, route.coordinates.count > 1 else { return }

        // Neither color nor width is read here: `rendererFor` styles the line
        // from what `observeRouteStyle` keeps current.
        let polyline = MKPolyline(coordinates: route.coordinates, count: route.coordinates.count)
        coordinator.routeOverlay = polyline
        // Before the overlay goes on, because MapKit asks for its renderer from
        // that call on.
        coordinator.cutRoute(route)
        if let ground = coordinator.groundOverlay {
            // Above the shared hikes' lines, the library's and the open
            // preview's, which lie in that order in this level. Naming the tile
            // overlay would slide this line under all of them.
            let below: any MKOverlay = coordinator.communityRoutes.last(where: \.line.isPreviewed)?.polyline
                ?? coordinator.libraryMap.overlay
                ?? coordinator.communityRoutes.last?.polyline
                ?? ground
            mapView.insertOverlay(polyline, above: below)
        } else {
            mapView.addOverlay(polyline, level: .aboveLabels)
        }
        addInferredOverlays(route, on: mapView, coordinator, above: polyline)
        // Above the inferred stretches, not the line: `insertOverlay(_:above:)`
        // inserts just above what it is given, so naming the line again would
        // put these underneath.
        addPausedOverlays(
            route,
            on: mapView,
            coordinator,
            above: coordinator.inferredRouteOverlays.last ?? polyline
        )

        if isNewHike {
            coordinator.fitToCurrentRoute(mapView, animated: true)
        }
    }

    /// Pulls the guide the controls hang off in by the side panel's width, and
    /// leaves the map full-bleed underneath.
    private func applySidePanelInset(_ coordinator: Coordinator) {
        #if canImport(UIKit)
        coordinator.sidePanelInset = sidePanelInset
        // The anchor is directional already: mirroring the inset for a
        // right-to-left layout would move the wrong edge. Written only when it
        // changes, since a constraint write requests layout.
        if coordinator.controlsLeadingConstraint?.constant != sidePanelInset {
            coordinator.controlsLeadingConstraint?.constant = sidePanelInset
        }
        #endif
    }

    func update(_ mapView: MKMapView, _ coordinator: Coordinator) {
        // Runs on every SwiftUI-driven pass, so each step has to be free when
        // nothing it reads has moved.
        applySidePanelInset(coordinator)
        #if os(iOS)
        applyBuiltInControlMargins(to: mapView)
        #endif
        applyTileSource(to: mapView, coordinator)
        applyTileLayer(to: mapView, coordinator)
        updateRoute(mapView, coordinator)
        // After `updateRoute`, which sets the `routeID` that decides whether the
        // first fix may move the map. Only the first call starts anything.
        coordinator.observeLocation(locationManager, on: mapView)
        // The panel's inset and the base map are written above. The map's own
        // size reaches the same call through ``MapLayoutObserver``, and the
        // sheet's position through `observeSheetMetrics`.
        coordinator.applySheetTopIfGeometryChanged(on: mapView)
    }

    #if os(macOS)
    func makeNSView(context: Context) -> MKMapView { makeMapView(context.coordinator) }
    func updateNSView(_ mapView: MKMapView, context: Context) { update(mapView, context.coordinator) }
    #else
    func makeUIView(context: Context) -> MKMapView {
        makeMapView(context.coordinator, drawingTips: context.environment.appTips)
    }
    func updateUIView(_ mapView: MKMapView, context: Context) { update(mapView, context.coordinator) }
    #endif

}

// MARK: - The hiking-route layer

extension MapView {
    /// Puts the hiking-route layer on, takes it off, and credits it either
    /// way. No-op while nothing about it changed.
    private func applyTileLayer(to mapView: MKMapView, _ coordinator: Coordinator) {
        guard coordinator.applyTileLayer(tileLayer, squares: hikingRouteSquares, on: mapView) else { return }
        #if os(iOS)
        // Over Apple's map the line comes back for the layer's credits alone.
        coordinator.attributionView?.update(with: drawnAttribution)
        coordinator.applyCreditLineClearance()
        #endif
    }

    /// Everything the line on the map has to credit: the selected map's
    /// parties, then the layer's, each once.
    private var drawnAttribution: TileAttribution? {
        TileAttribution.drawn(base: base.tileSource?.attribution, layer: tileLayer?.attribution)
    }
}

// MARK: - The route's qualified stretches

extension MapView {
    /// Draws the stretches that were inferred over the solid line, which stays
    /// whole underneath: dashes in a hole would read as a gap in the route.
    private func addInferredOverlays(
        _ route: DisplayedRoute,
        on mapView: MKMapView,
        _ coordinator: Coordinator,
        above base: MKPolyline
    ) {
        guard !route.inferredSegments.isEmpty else { return }
        let overlays = route.inferredSegments.map { segment in
            MKPolyline(coordinates: segment, count: segment.count)
        }
        coordinator.inferredRouteOverlays = overlays
        for overlay in overlays {
            mapView.insertOverlay(overlay, above: base)
        }
    }

    /// Draws the stretches the recording was paused across, in the gaps the
    /// route line leaves for them: a paused leg is not trail, and over a solid
    /// line a drive between two walked pieces read as one. The overlay is still
    /// the whole route, which the fit and the scrub measure, and only its stroke
    /// has gaps: see `DirectionalPolylineRenderer+Pauses.swift`. These go on
    /// last, so a stretch that is both paused and inferred shows the pause.
    private func addPausedOverlays(
        _ route: DisplayedRoute,
        on mapView: MKMapView,
        _ coordinator: Coordinator,
        above base: MKPolyline
    ) {
        guard !route.pausedSegments.isEmpty else { return }
        let overlays = route.pausedSegments.map { segment in
            MKPolyline(coordinates: segment, count: segment.count)
        }
        coordinator.pausedRouteOverlays = overlays
        for overlay in overlays {
            mapView.insertOverlay(overlay, above: base)
        }
    }
}

// MARK: - When an update is worth running

extension MapView {
    /// Lets `.equatable()` skip `updateUIView`, which SwiftUI otherwise calls on
    /// every ancestor pass, the sheet's per-frame drag included. The models are
    /// compared by identity: the coordinator observes their contents itself.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.route == rhs.route
            && lhs.routeStyle === rhs.routeStyle
            && lhs.highlight === rhs.highlight
            && lhs.walkHighlight === rhs.walkHighlight
            && lhs.routeShading === rhs.routeShading
            && lhs.recordingTrace === rhs.recordingTrace
            && lhs.sheetMetrics === rhs.sheetMetrics
            && lhs.base == rhs.base
            && lhs.tileLayer == rhs.tileLayer
            && lhs.hikingRouteSquares === rhs.hikingRouteSquares
            && lhs.mapController === rhs.mapController
            && lhs.drawnRouteTap === rhs.drawnRouteTap
            && lhs.locationAccessPrompt === rhs.locationAccessPrompt
            && lhs.mapModes === rhs.mapModes
            && lhs.locationManager === rhs.locationManager
            && lhs.photoCapture === rhs.photoCapture
            && lhs.photoPins === rhs.photoPins
            && lhs.placePins === rhs.placePins
            && lhs.trailMaker === rhs.trailMaker
            && lhs.recordingEntry === rhs.recordingEntry
            && lhs.activityCapsule === rhs.activityCapsule
            && lhs.community === rhs.community
            && lhs.searchCompleter === rhs.searchCompleter
            && lhs.libraryLines === rhs.libraryLines
            && lhs.walk === rhs.walk
            && lhs.junctionGuide === rhs.junctionGuide
            && lhs.countryOutlines === rhs.countryOutlines
            && lhs.routeTrim === rhs.routeTrim
            && lhs.weatherFocus === rhs.weatherFocus
            && lhs.sidePanelInset == rhs.sidePanelInset
    }
}

#if os(iOS)
private extension MapView {
    /// Where MapKit's own compass and scale may sit. They cannot be constrained:
    /// MapKit lays them out against the map's layout margins, whose default of 8
    /// points put the scale against the top edge, and behind ``MapSidePanel``.
    ///
    /// `insetsLayoutMarginsFromSafeArea` stays on, so each margin is a floor:
    /// the effective one is this or the safe area, whichever is larger. The panel
    /// is wider than any device's side inset, so its width is not added to one.
    private func applyBuiltInControlMargins(to mapView: MKMapView) {
        let margins = NSDirectionalEdgeInsets(
            top: Self.controlInset,
            leading: sidePanelInset + Self.controlInset,
            bottom: Self.controlInset,
            trailing: Self.controlInset
        )
        // Written only when it changes: a margin write invalidates the map's
        // layout, and this runs on every update.
        guard mapView.directionalLayoutMargins != margins else { return }
        mapView.directionalLayoutMargins = margins
    }

    /// The safe area the map's controls are aligned to, less the side panel's
    /// width, which its leading constraint is kept to take.
    private func makeControlsGuide(in mapView: MKMapView, _ coordinator: Coordinator) -> UILayoutGuide {
        let safeArea = mapView.safeAreaLayoutGuide
        let controls = UILayoutGuide()
        mapView.addLayoutGuide(controls)

        let leading = controls.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor)
        let trailing = controls.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor)
        coordinator.controlsLeadingConstraint = leading

        NSLayoutConstraint.activate([
            leading,
            trailing,
            controls.topAnchor.constraint(equalTo: safeArea.topAnchor),
            controls.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
        ])
        return controls
    }
}
#endif
