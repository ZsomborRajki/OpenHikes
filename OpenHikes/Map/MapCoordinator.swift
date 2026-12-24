//
//  MapCoordinator.swift
//  OpenHikes
//
//  MapView's MKMapViewDelegate: owns the map's overlays/annotations and
//  applies RouteHighlight/SheetMetrics/MapController/LocationManager changes
//  imperatively, keeping continuous updates entirely off SwiftUI's render path.
//

import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView {
    final class Coordinator: NSObject, MKMapViewDelegate {
        /// Whether the first fix has had its one chance: see
        /// ``centerOnUser(_:on:)``. Spent whichever way it goes, so a later
        /// deselection doesn't hand the next fix a recenter nobody asked for.
        var hasHandledFirstFix = false
        /// Where a UI-test launch asked the map to start, handled as the first fix.
        /// A property so a suite can hand one over; see
        /// ``AppLaunchEnvironment/Configuration/mapStart``.
        var launchMapStart = AppLaunchEnvironment.launch.mapStart
        /// `observeLocation` is called on every update pass and must start once.
        private var isObservingLocation = false
        var routeID: UUID?
        /// Which line of `routeID`'s hike is drawn, see ``DisplayedRoute/revision``.
        /// Beside the id, because a new hike is fitted to and a new line for the
        /// same hike is not.
        var routeRevision: Int?
        /// Whether `routeID`'s hike has been fitted to. Not as its first line
        /// arrives, which is empty when the read of it failed.
        var hasFittedRoute = false
        var routeOverlay: MKPolyline?
        /// The stretches of the drawn route that were inferred. Overlays of their
        /// own because MapKit styles a polyline as a whole; so are the paused ones.
        var inferredRouteOverlays: [MKPolyline] = []
        /// The stretches the recording was paused across.
        var pausedRouteOverlays: [MKPolyline] = []
        /// The drawn route cut at its pauses, which its renderer strokes in place
        /// of the whole line. Empty for a route that was never paused.
        var routeRuns: [MKPolyline] = []
        var routePausedLegs: Set<Int> = []
        /// The stretches a finished walk covered, each drawn twice, as a casing and
        /// a line, so they stand out from the route they sit on.
        var walkHighlightCasingOverlays: [MKPolyline] = []
        var walkHighlightOverlays: [MKPolyline] = []
        var walkTimeLeft = WalkTimeLeftMapState()
        var recordingChunkOverlays: [MKPolyline] = []
        /// The tail's walked runs: one, but for while a pause is inside the live
        /// matcher's window.
        var recordingTailOverlays: [MKPolyline] = []
        /// The stretches the recording was paused across: between its sealed
        /// chunks, each added once, and inside its tail.
        var recordingPausedOverlays: [MKPolyline] = []
        var recordingTailPausedOverlays: [MKPolyline] = []
        /// How many of the trace's chunks are drawn. Not the count of their
        /// overlays: a fix alone between two pauses is a chunk with no line.
        private var appliedChunkCount = 0
        private var recordingTraceGeneration = -1
        /// What the drawn tail corresponds to. `nil` means nothing is drawn, which
        /// is not "drawn at revision 0".
        private var appliedTailRevision: Int?
        /// Whether the app is in the foreground.
        ///
        /// The recording trace changes at GPS frequency, and in the background each
        /// fix would cost a polyline and an overlay swap nobody sees. So applying it
        /// waits for the return and is caught up in one pass; the trace itself keeps
        /// accumulating. The walk's time left waits the same way. Notifications
        /// rather than `scenePhase`, which would put this on SwiftUI's render path.
        private(set) var isForeground = true
        private var pendingRecordingTrace = false
        private weak var observedRecordingTrace: RecordingTrace?
        private weak var observedRecordingMapView: MKMapView?
        /// Held because releasing a ``LifecycleObservation`` ends it: dropped here,
        /// the registration would be gone before the first fix. It is also the whole
        /// of the deregistration, so there is no `deinit`.
        private var scenePhaseObservers: [LifecycleObservation] = []

        /// The live renderer for the route line, so a tint change recolors it
        /// without rebuilding the overlay.
        weak var routeRenderer: DirectionalPolylineRenderer?
        let overlayStack = MapOverlayStack()
        var tileOverlay: TileOverlay?
        var tileSourceKey: String?
        /// Whether the map under ``tileOverlay`` is the satellite terrain: see
        /// `MapCoordinator+TerrainUnderTiles.swift`.
        var tilesOnTerrain = false
        var layerOverlay: HikingRoutesOverlay?
        var tileLayerKey: String?
        /// The style the line is drawn in, kept current by `observeRouteStyle` and
        /// read by `rendererFor`.
        var routeTint: Color = RouteStyle.defaultTint
        var routeWidth: Double = RouteStyle.defaultWidth
        var routePattern: RouteLinePattern = RouteStyle.defaultPattern
        /// `nil` where the hiker picked none and the map decides.
        var routeBorder: Color?
        /// The stretches the line is colored by, and the hike they were measured
        /// along.
        var shadedStretches: [(shade: RouteShade, polyline: MKPolyline)] = []
        var shadedHikeID: UUID?
        var highlightAnnotation: MKPointAnnotation?

        // MARK: Tracking button

        var trackingBottomConstraint: NSLayoutConstraint?
        /// The opacity the sheet's position calls for, one for the whole row,
        /// remembered so a control that comes up mid-drag arrives at it.
        var sheetAlpha: CGFloat = 1

        #if canImport(UIKit)
        /// The glass pill the "my location" button stands in, not the
        /// `MKUserTrackingButton` inside it: it has the control's real size, which
        /// the clamp under the safe area measures, and the walk up the hierarchy
        /// that claims a tap reaches it from either button.
        weak var trackingButton: UIView?
        /// The button inside that pill, held to recolor its glyph.
        weak var trackingGlyph: MKUserTrackingButton?
        /// The one in its place when the hiker has refused location. Exactly one of
        /// the two is on screen.
        weak var refusedTrackingButton: UIButton?
        #endif
        #if os(iOS)
        /// Which edge the pill is held against: see `MapTrailingBarColumn.swift`.
        var trackingPillPlacement: TrackingPillPlacement?
        #endif

        // MARK: 2D button

        #if os(iOS)
        weak var flattenButton: UIView?
        /// Whether the button is up or on its way up, compared on every frame the
        /// camera moves so a fade starts only when the answer changes.
        var isFlattenButtonShown = false
        /// Set by a tap and cleared where the camera it started comes to rest, so
        /// the frames of the flattening do not bring the button back.
        var isFlattening = false
        var junctionButton = JunctionButtonParts()
        var traceMap = TrailTraceMapParts()
        var activityCapsule = ActivityCapsuleParts()
        #endif

        weak var sheetMetrics: SheetMetrics?
        /// The geometry the row of controls was last placed against, so an update
        /// or a layout pass that moved none of it is skipped.
        var lastAppliedGeometry: RowGeometry?

        // MARK: Side panel
        // The width of ``MapSidePanel``, off the guide the map's controls hang off:
        // see `MapView.applySidePanelInset(_:)`.

        var controlsLeadingConstraint: NSLayoutConstraint?

        // MARK: Camera pill

        #if os(iOS)
        var photoControlsClearance: CreditLineClearance?
        weak var photoControls: MapPhotoControlsView?
        #endif

        // MARK: Attribution

        var attributionBottomConstraint: NSLayoutConstraint?

        #if canImport(UIKit)
        weak var attributionView: MapAttributionView?
        #endif

        weak var photoCaptureController: PhotoCaptureController?

        // MARK: Trail maker
        // The pill takes turns with the camera's in one slot, on the inverse
        // signal, so the two can never both draw.

        #if os(iOS)
        weak var trailDraftControls: MapTrailDraftControlsView?
        /// Its own pair, because a constraint belongs to one view: see
        /// ``CreditLineClearance``.
        var trailDraftClearance: CreditLineClearance?
        #endif

        weak var trailDraftController: TrailDraftController?
        /// One polyline a leg, since a leg is the thing that has a state.
        var trailDraftOverlays: [MKPolyline] = []
        /// Which state each of those is drawn in, by object identity rather than
        /// on a subclass of `MKPolyline`, so MapKit's answers stay of one kind.
        var trailDraftLegStyles: [ObjectIdentifier: TrailLegSnap] = [:]
        var trailDraftAnnotations: [TrailDraftWaypointAnnotation] = []
        /// What the draft's lines correspond to, so republishing the same draft
        /// removes and re-adds nothing. The legs rather than the points, because an
        /// answer landing changes a leg without moving a point.
        var trailDraftLegs: [TrailLeg] = []
        /// The rest of what the pins and bubbles were drawn from, the pins' places
        /// included, which a press is measured against.
        var trailDraftDrawn = TrailDraftDrawnState()
        var trailDraftRouteChoices = TrailDraftRouteChoiceLayer()
        var trailDraftShades = TrailDraftShadeLayer()
        /// The pin a tap on open ground dropped, while the place sheet is up on it.
        var trailDraftDroppedPin: TrailDraftDroppedPin?
        /// The stop whose card is up, drawn larger, and the dashed line of what the
        /// card's button would add.
        var trailDraftPreview = TrailDraftPreviewLayer()
        var trailDraftPlaceAnnotations: [TrailPlaceAnnotation] = []
        var trailDraftPhotoAnnotations: [TrailDraftPhotoAnnotation] = []
        /// The places of the hike whose screen is pushed. Never on screen with the
        /// maker's: ``TrailPlacePinController`` withdraws these the moment its
        /// screen is not on top.
        var hikePlaceAnnotations: [TrailPlaceAnnotation] = []
        weak var hikePlaceController: TrailPlacePinController?
        var placePlacement = PlacePlacementState()
        var placesAroundMap = PlacesAroundMapState()
        var countryOutlineMap = CountryOutlineMapState()
        var routeTrimMap = RouteTrimMapState()
        var tipCards = MapTipCardState()

        #if canImport(UIKit)
        /// The maker's own *Search this area*, never on screen at the same time as
        /// the Community tab's.
        weak var trailPointSearchControl: MapAreaSearchView?
        #endif

        #if canImport(UIKit)
        /// The press that moves a waypoint, held so it cannot be installed twice.
        var trailDraftDragRecognizer: UILongPressGestureRecognizer?
        #endif

        /// The drag the last pass drew, so a restore knows which pin and which two
        /// lines to put back. The draft's untracked channel is the source.
        var trailDraftDrag: TrailWaypointDrag?
        /// How far the pin was from the finger when the press was recognized, kept
        /// for the whole gesture so the point does not jump.
        var trailDraftDragOffset: CGSize = .zero
        /// Whether this drag is why the map is not scrolling, so a map that was
        /// already still is left still.
        var trailDraftDragPausedScrolling = false

        // MARK: Photo pins

        var photoAnnotations: [PhotoMapAnnotation] = []
        weak var photoPinController: PhotoMapPinController?
        /// The last ``PinSelection`` token a pin answered, so republishing the same
        /// pins does not reopen a callout the hiker has dismissed.
        var appliedPhotoPinSelection: Int?

        // MARK: Community
        // The coordinator owns none of the controllers it points at, so each is
        // weak: a strong one would be the map keeping a model alive.

        /// Told where the map settled, and read for the shared hikes to draw.
        weak var community: CommunityBrowser?
        weak var searchCompleter: SearchCompleter?
        weak var weatherFocus: WeatherFocus?
        /// Whether the map turned to follow the hiker before it knew where they
        /// are, and still owes ``weatherFocus`` their position.
        var owesWeatherTheHiker = false

        var communityAnnotations: [CommunityMapAnnotation] = []
        var communityCommonsPhotoAnnotations: [CommunityCommonsPhotoAnnotation] = []
        /// The markers where the open preview's photographs were taken, empty when
        /// no preview is up.
        var communityPhotoAnnotations: [CommunityPhotoMapAnnotation] = []
        /// The counterpart of ``appliedPhotoPinSelection``.
        var appliedCommunityPhotoPinSelection: Int?
        /// The shared hikes' lines, drawn faded beneath the hiker's route.
        var communityRoutes: [CommunityRouteDrawing] = []
        /// Every line drawn with an outline the map decides, held weakly so a
        /// renderer MapKit lets go goes here too. The library's lines are one
        /// renderer of their own, ``LibraryLinesMapState/renderer``.
        let mapOutlinedLines = NSHashTable<BorderedPolylineRenderer>.weakObjects()
        var libraryMap = LibraryLinesMapState()
        /// The dot on the open preview's line that its elevation chart moves.
        var communityPreviewHighlight: CommunityPreviewHighlightAnnotation?
        /// Whether a callout is open, which the area-search pill gives way to.
        var hasOpenCallout = false
        /// Whether the trail maker has the strip at the top of the map. The
        /// *Community* tab's pins, photographs and lines are off the map meanwhile.
        var isDrawingTrail = false
        /// The last preview the camera was moved for, so opening one hike fits its
        /// route once rather than on every rebuild.
        var fittedPreviewListingID: String?

        weak var drawnRouteTap: DrawnRouteTap?

        #if canImport(UIKit)
        /// The recognizer that answers a tap on any line drawn here, held so the
        /// delegate can tell it from the map's others.
        var routeTapRecognizer: UITapGestureRecognizer?

        weak var areaSearchControl: MapAreaSearchView?
        #endif

        /// The distance, in points, within which the highlight dot and the "my
        /// location" puck overlap, about the size of either.
        static let overlapThresholdPoints: CGFloat = 20

        private static let routeInsetStandard: CGFloat = 60
        private static let routeInsetTop: CGFloat = 80
        private static let initialCenterMeters: CLLocationDistance = 2000
        private static let recordingAlpha: CGFloat = 0.9
        private static let recordingWidth: CGFloat = 4
        static let overlapFadedAlpha: CGFloat = 0.25

        /// Edge padding used whenever the map is fitted to the route.
        #if os(macOS)
        static let routeInsets = NSEdgeInsets(
            top: routeInsetStandard,
            left: routeInsetStandard,
            bottom: routeInsetStandard,
            right: routeInsetStandard
        )
        #else
        static let routeInsets = UIEdgeInsets(
            top: routeInsetTop,
            left: routeInsetStandard,
            bottom: routeInsetTop,
            right: routeInsetStandard
        )
        #endif

        /// The room the side panel takes beyond the safe leading edge.
        var sidePanelInset: CGFloat = 0

        /// Observes the camera commands. Each re-registers only its own tracking,
        /// or bumping one would re-arm the others and they would multiply.
        func observeMapController(_ controller: MapController, on mapView: MKMapView) {
            observeFitRoute(controller, on: mapView)
            observeShowRegion(controller, on: mapView)
            observeFollowUser(controller, on: mapView)
        }

        private func observeFitRoute(_ controller: MapController, on mapView: MKMapView) {
            reobserving(self, mapView, controller) {
                _ = controller.fitRouteRequest
            } onChange: { coordinator, map, model in
                coordinator.fitToCurrentRoute(map, animated: true)
                coordinator.observeFitRoute(model, on: map)
            }
        }

        private func observeShowRegion(_ controller: MapController, on mapView: MKMapView) {
            reobserving(self, mapView, controller) {
                _ = controller.showRegionRequest
            } onChange: { coordinator, map, model in
                coordinator.applyRegionRequest(of: model, on: map)
                coordinator.observeShowRegion(model, on: map)
            }
        }

        private func observeFollowUser(_ controller: MapController, on mapView: MKMapView) {
            reobserving(self, mapView, controller) {
                _ = controller.followUserRequest
            } onChange: { coordinator, map, model in
                map.setUserTrackingMode(.follow, animated: true)
                coordinator.observeFollowUser(model, on: map)
            }
        }

        /// Started from `update(_:_:)` rather than from `makeMapView`, so that
        /// `updateRoute` has set `routeID` by the first check: `centerOnUser` has to
        /// know whether a route is selected.
        func observeLocation(_ locationManager: LocationManager, on mapView: MKMapView) {
            guard !isObservingLocation else { return }
            isObservingLocation = true
            // Ahead of the feed, so a launch that named its start spends the first
            // fix's one chance on it.
            centerOnUser(launchMapStart, on: mapView)
            trackLocation(locationManager, on: mapView)
        }

        /// Watches for the first fix, and stops there: nothing here acts on a later
        /// one, and a registration would wake the map for each of them.
        private func trackLocation(_ locationManager: LocationManager, on mapView: MKMapView) {
            centerOnUser(locationManager.coordinate, on: mapView)
            guard !hasHandledFirstFix else { return }
            reobserving(self, mapView, locationManager) {
                _ = locationManager.coordinate
            } onChange: { coordinator, map, model in
                coordinator.trackLocation(model, on: map)
            }
        }

        /// Centers the map on the user's first fix, once. A route on the map owns
        /// the viewport, and the chance is spent rather than saved. A map asked to
        /// follow the hiker already goes to that fix by itself, and `setRegion`
        /// would end the following.
        ///
        /// The one camera move that does not go through the focus area. Every other
        /// one is asked for by something that also puts the sheet at its middle
        /// detent, see ``SheetPresentation/makeRoomForTheMap()``; at launch the sheet
        /// is compact, and framing against the middle detent would leave the bottom
        /// half of the screen empty.
        private func centerOnUser(_ coordinate: CLLocationCoordinate2D?, on mapView: MKMapView) {
            guard let coordinate, !hasHandledFirstFix else { return }
            hasHandledFirstFix = true
            guard routeID == nil, mapView.userTrackingMode == .none else { return }
            let region = MKCoordinateRegion(
                center: coordinate,
                latitudinalMeters: Self.initialCenterMeters,
                longitudinalMeters: Self.initialCenterMeters
            )
            mapView.setRegion(region, animated: true)
        }

        /// Restyles the line as its style changes. A color well and a width slider
        /// write at touch frequency, which must not travel through SwiftUI.
        func observeRouteStyle(_ style: RouteStyle, on mapView: MKMapView) {
            applyRouteStyle(
                tint: style.tint,
                width: style.width,
                pattern: style.pattern,
                border: style.border,
                on: mapView
            )
            reobserving(self, mapView, style) {
                _ = style.tint
                _ = style.width
                _ = style.pattern
                _ = style.border
            } onChange: { coordinator, map, model in
                coordinator.observeRouteStyle(model, on: map)
            }
        }

        /// Restyles the drawn line without rebuilding its overlay. With no renderer
        /// yet, recording the values is enough: `rendererFor` styles from them.
        private func applyRouteStyle(
            tint: Color,
            width: Double,
            pattern: RouteLinePattern,
            border: Color?,
            on mapView: MKMapView
        ) {
            let tintChanged = routeTint != tint
            let widthChanged = routeWidth != width
            let patternChanged = routePattern != pattern
            let borderChanged = routeBorder != border
            guard tintChanged || widthChanged || patternChanged || borderChanged else { return }
            routeTint = tint
            routeWidth = width
            routePattern = pattern
            routeBorder = border
            if let renderer = routeRenderer {
                applyStyle(to: renderer, on: mapView)
                renderer.setNeedsDisplay()
            }
            // The inferred and paused stretches take the same tint, or they would
            // keep the old one until the selection changes.
            for overlay in inferredRouteOverlays {
                guard let renderer = mapView.renderer(for: overlay)
                    as? MKPolylineRenderer else { continue }
                applyInferredStyle(to: renderer)
                renderer.setNeedsDisplay()
            }
            for overlay in pausedRouteOverlays {
                guard let renderer = mapView.renderer(for: overlay)
                    as? MKPolylineRenderer else { continue }
                applyPausedStyle(to: renderer)
                renderer.setNeedsDisplay()
            }
            // The dot and the photo markers mirror the tint.
            if tintChanged {
                // The stretches take the line's alpha.
                applyRouteShades()
                refreshHighlightColor(on: mapView)
                refreshPhotoPinColor(on: mapView)
            }
        }

        func observeHighlight(_ highlight: RouteHighlight, on mapView: MKMapView) {
            applyHighlight(highlight.coordinate, on: mapView)
            reobserving(self, mapView, highlight) {
                _ = highlight.coordinate
            } onChange: { coordinator, map, model in
                coordinator.observeHighlight(model, on: map)
            }
        }

        /// Applies the live recording's immutable chunks and its bounded tail.
        func observeRecordingTrace(_ trace: RecordingTrace, on mapView: MKMapView) {
            observedRecordingTrace = trace
            observedRecordingMapView = mapView
            startObservingScenePhaseIfNeeded()
            if isForeground {
                applyRecordingTrace(trace, on: mapView)
            } else {
                // Still re-registered below: the work is deferred, not dropped.
                pendingRecordingTrace = true
            }
            reobserving(self, mapView, trace) {
                _ = trace.revision
            } onChange: { coordinator, map, model in
                coordinator.observeRecordingTrace(model, on: map)
            }
        }
    }
}

// MARK: - Recording trace overlays

private extension MapView.Coordinator {
    /// Registers for the lifecycle messages that gate the recording trace.
    ///
    /// The handler runs *in* the post, synchronously, and must not grow a hop of
    /// its own: a fix already in flight would be drawn after the app had gone
    /// away. `MapCoordinatorLifecycleTests` pins it.
    func startObservingScenePhaseIfNeeded() {
        #if os(iOS) || os(visionOS)
        guard scenePhaseObservers.isEmpty else { return }
        let center = NotificationCenter.default
        scenePhaseObservers = [
            LifecycleObservation(.didEnterBackground, on: center) { [weak self] in
                self?.isForeground = false
            },
            LifecycleObservation(.willEnterForeground, on: center) { [weak self] in
                self?.resumeForegroundDrawing()
            },
        ]
        #endif
    }

    /// One catch-up pass for everything that arrived while the app was away: the
    /// trace is a snapshot of the whole recording, not a stream of changes.
    func resumeForegroundDrawing() {
        isForeground = true
        applyPendingWalkTimeLeft()
        guard pendingRecordingTrace,
              let trace = observedRecordingTrace,
              let mapView = observedRecordingMapView
        else {
            pendingRecordingTrace = false
            return
        }
        pendingRecordingTrace = false
        applyRecordingTrace(trace, on: mapView)
    }

    func applyRecordingTrace(
        _ trace: RecordingTrace,
        on mapView: MKMapView
    ) {
        if recordingTraceGeneration != trace.generation {
            mapView.removeOverlays(recordingChunkOverlays + recordingPausedOverlays)
            removeRecordingTail(from: mapView)
            recordingChunkOverlays = []
            recordingPausedOverlays = []
            appliedChunkCount = 0
            recordingTraceGeneration = trace.generation
            // The overlays are gone, so the token of what was drawn is too, or
            // the rebuild below would find nothing to do.
            appliedTailRevision = nil
        }

        // Every overlay is kept before it is added: MapKit may ask for its
        // renderer while adding it, and the lookup is by identity.
        var added: [MKPolyline] = []
        while appliedChunkCount < trace.committedChunks.count {
            let chunk = trace.committedChunks[appliedChunkCount]
            if chunk.count > 1 {
                let line = MKPolyline(coordinates: chunk, count: chunk.count)
                recordingChunkOverlays.append(line)
                added.append(line)
            }
            // The point the walk resumed at always follows a chunk a pause sealed,
            // so the leg is there to draw.
            let leg = trace.pausedLeg(afterChunk: appliedChunkCount)
            if !leg.isEmpty {
                let pause = MKPolyline(coordinates: leg, count: leg.count)
                recordingPausedOverlays.append(pause)
                added.append(pause)
            }
            appliedChunkCount += 1
        }

        // Only when the tail changed: `MKPolyline` is immutable, so updating
        // one means allocating it anew and having MapKit re-render it, the most
        // expensive thing on the per-fix path.
        if appliedTailRevision != trace.tailRevision {
            appliedTailRevision = trace.tailRevision
            removeRecordingTail(from: mapView)
            let runs = TrailRuns(pointCount: trace.tail.count, pauseIndices: trace.tailPauseIndices)
            recordingTailOverlays = runs.walkedRuns.map { run in
                MKPolyline(coordinates: Array(trace.tail[run]), count: run.count)
            }
            recordingTailPausedOverlays = runs.pausedStretches.map { stretch in
                MKPolyline(coordinates: Array(trace.tail[stretch]), count: stretch.count)
            }
            added += recordingTailOverlays + recordingTailPausedOverlays
        }
        for overlay in added {
            mapView.addOverlay(overlay, level: .aboveLabels)
        }
    }

    func removeRecordingTail(from mapView: MKMapView) {
        for overlay in recordingTailOverlays + recordingTailPausedOverlays {
            mapView.removeOverlay(overlay)
        }
        recordingTailOverlays = []
        recordingTailPausedOverlays = []
    }
}

// MARK: - MKMapViewDelegate

extension MapView.Coordinator {
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        // A map feature is MapKit's own, for a label a tap selected while
        // drawing, and is deselected at once.
        guard !(annotation is MKUserLocation), !(annotation is MKMapFeatureAnnotation) else { return nil }
        if let photoAnnotation = annotation as? PhotoMapAnnotation {
            return photoAnnotationView(for: photoAnnotation, on: mapView)
        }
        if let communityAnnotation = annotation as? CommunityMapAnnotation {
            return communityAnnotationView(for: communityAnnotation, on: mapView)
        }
        if let communityPhoto = annotation as? CommunityPhotoMapAnnotation {
            return communityPhotoAnnotationView(for: communityPhoto, on: mapView)
        }
        // The maker's kinds and the *Community* tab's photographs.
        if let owned = ownedAnnotationView(for: annotation, on: mapView) { return owned }
        if let walkTime = walkTimeLeftView(for: annotation, on: mapView) { return walkTime }
        if let previewDot = communityPreviewHighlightView(for: annotation, on: mapView) { return previewDot }

        // What is left is the selected hike's own dot.
        return highlightDotView(for: annotation, tint: routeTint, reuseIdentifier: "routeHighlight", on: mapView)
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        // Beside `didSelect` below: MapKit resets this on its own view, so it
        // does not suppress the callout by itself.
        mapView.view(for: userLocation)?.canShowCallout = false
        updateHighlightOpacity(on: mapView)
        settleWeatherFocus(hikerAt: userLocation.location?.coordinate)
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        // `canShowCallout = false` does not reliably suppress MapKit's callout
        // for the blue dot, so it is deselected at once.
        guard view.annotation is MKUserLocation else {
            // The app's own places and photographs open a screen or a card rather
            // than a callout.
            if selectOwnedAnnotation(view, on: mapView) { return }
            // A selection is not a callout: a highlight dot is selectable and shows
            // none, so the pill stays for it and nothing is felt.
            withdrawAreaSearchForCallout(open: view.canShowCallout)
            if view.canShowCallout { HapticMoment.targetHit.play() }
            return
        }
        mapView.deselectAnnotation(view.annotation, animated: false)
    }

    func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
        guard !(view.annotation is MKUserLocation) else { return }
        withdrawAreaSearchForCallout(open: false)
    }

    #if canImport(UIKit)
    /// The way in from a shared hike's callout, which is closed first, or it
    /// would still stand when the hiker comes back to the map.
    func mapView(
        _ mapView: MKMapView,
        annotationView view: MKAnnotationView,
        calloutAccessoryControlTapped control: UIControl
    ) {
        guard let annotation = view.annotation as? CommunityMapAnnotation else { return }
        mapView.deselectAnnotation(annotation, animated: true)
        community?.open(annotation.listing)
    }
    #endif

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        applyTerrainUnderTiles(on: mapView)
        #if os(iOS)
        flattenButtonRegionDidSettle(on: mapView)
        #endif
        // A place being added goes wherever the map came to rest under its pin.
        placePlacementRegionDidSettle(on: mapView)
        // Zooming changes the distance on screen between two fixed coordinates.
        updateHighlightOpacity(on: mapView)
        // The settled region rather than `mapViewDidChangeVisibleRegion`, which
        // fires once a frame through a pan, and the part of the map the hiker can
        // see rather than what runs on under the sheet. A pan asks the network
        // nothing: ``CommunityBrowser/regionDidSettle(_:)`` has the one exception,
        // a tab just opened.
        let searchable = areaSearchRegion(of: mapView, sheet: .atMiddleDetent)
        community?.regionDidSettle(searchable)
        trailDraftController?.finder.regionDidSettle(searchable)
        placesAroundMap.around?.finder.regionDidSettle(searchable)
        searchCompleter?.regionDidSettle(mapView.region)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        // The tiles and the hiking routes over them, then the outlined countries.
        if let renderer = groundRenderer(for: overlay) ?? countryOutlineRenderer(for: overlay, on: mapView) {
            return renderer
        }
        // Every hike in the library but the selected one, in one overlay.
        if let library = overlay as? LibraryLinesOverlay {
            return libraryLinesRenderer(for: library, on: mapView)
        }
        if let polyline = overlay as? MKPolyline {
            // A walk's stretches, a trim's covers and a shared hike's line come
            // before every style below, which describe the hiker's own route.
            if let renderer = walkHighlightRenderer(for: polyline) ?? routeTrimRenderer(for: polyline)
                ?? communityRouteRenderer(for: polyline, on: mapView) {
                return renderer
            }
            // The trail being drawn, its other routes and its colors.
            if let renderer = trailDraftOverlayRenderer(for: polyline, on: mapView) {
                return renderer
            }
            if recordingPausedOverlays.contains(where: { $0 === polyline })
                || recordingTailPausedOverlays.contains(where: { $0 === polyline }) {
                let renderer = MKPolylineRenderer(polyline: polyline)
                Self.applyPausedStyle(to: renderer, tint: .systemRed, lineWidth: Self.recordingWidth)
                return renderer
            }
            if recordingTailOverlays.contains(where: { $0 === polyline })
                || recordingChunkOverlays.contains(where: { $0 === polyline }) {
                let renderer = BorderedPolylineRenderer(polyline: polyline)
                outlineByTheMap(renderer, on: mapView)
                #if os(macOS)
                renderer.strokeColor = NSColor.systemRed.withAlphaComponent(Self.recordingAlpha)
                #else
                renderer.strokeColor = UIColor.systemRed.withAlphaComponent(Self.recordingAlpha)
                #endif
                renderer.lineWidth = Self.recordingWidth
                renderer.lineDashPattern = [10, 6]
                renderer.lineJoin = .round
                renderer.lineCap = .round
                return renderer
            }
            if inferredRouteOverlays.contains(where: { $0 === polyline }) {
                return inferredRouteRenderer(for: polyline)
            }
            if pausedRouteOverlays.contains(where: { $0 === polyline }) {
                let renderer = MKPolylineRenderer(polyline: polyline)
                applyPausedStyle(to: renderer)
                return renderer
            }
            let renderer = DirectionalPolylineRenderer(polyline: polyline)
            applyStyle(to: renderer, on: mapView)
            renderer.setRuns(routeRuns, pausedLegs: routePausedLegs)
            routeRenderer = renderer
            applyRouteShades()
            return renderer
        }
        return MKOverlayRenderer(overlay: overlay)
    }
}
