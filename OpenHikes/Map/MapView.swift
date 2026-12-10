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

    /// The `tileSourceKey` standing for "no overlay, and this one of MapKit's
    /// maps". A key rather than `nil` so the coordinator can tell "the system
    /// base map is installed" apart from "nothing has been applied yet", which
    /// is what stops the very first update pass from removing an overlay it
    /// never added — and one per style, so switching between Apple's two maps
    /// is a change like any other.
    private static func systemBaseMapKey(_ style: SystemMapStyle) -> String {
        "system-base-map|\(style.rawValue)"
    }

    /// Source of the user's live location. Observed directly by the map (not
    /// via SwiftUI), the same technique `highlight`/`sheetMetrics` use, so the
    /// publishes that drive it (none at all while the user stands still — see
    /// `LocationManager`) never re-render any view. The map centers on the
    /// user's first fix, once, while no route is selected — see
    /// `Coordinator.observeLocation`.
    var locationManager: LocationManager

    /// An imported/selected route to draw and zoom to. Draws a line and fits the map to it.
    /// Geometry only — how it is drawn comes from `routeStyle` below.
    var route: DisplayedRoute?

    /// The drawn route's tint, width and line pattern. Observed directly by the
    /// map (not via SwiftUI) so a colour, width or pattern change restyles the
    /// existing polyline renderer without re-rendering any view — see
    /// ``RouteStyle``.
    var routeStyle: RouteStyle

    /// Observed directly by the map (not via SwiftUI) so scrubbing the elevation
    /// chart moves the marker without re-rendering any view.
    var highlight: RouteHighlight

    /// The stretches a finished walk covered. Observed directly by the map
    /// (not via SwiftUI) so the Walk Summary's *Show on Map* adds a handful of
    /// polylines without re-rendering any view — see ``WalkHighlight``.
    var walkHighlight: WalkHighlight

    /// The selected hike's line colours. Observed directly by the map
    /// (not via SwiftUI) so the answer landing recolours the line without
    /// re-rendering any view — see ``RouteShading``.
    var routeShading: RouteShading

    /// The growing recorded track. Its revision is observed directly by the
    /// coordinator so accepted fixes update only MapKit overlays.
    var recordingTrace: RecordingTrace

    /// Observed directly by the map (not via SwiftUI) so dragging the sheet
    /// repositions the "my location" button without re-rendering any view.
    var sheetMetrics: SheetMetrics

    /// What is drawn under everything else: the selected tile source
    /// (provider + resolved template), or which of MapKit's own maps is left
    /// in place when the selection draws no raster tiles. Changing it
    /// rebuilds (or removes) the overlay, or reconfigures the map, on the next
    /// update — on the same `MKMapView` either way.
    var base: MapBase

    /// The layer drawn over that map — OpenStreetMap's hiking routes — or
    /// `nil` while the switch for it is off. Over every map, Apple's
    /// included, and beneath every line; see `MapCoordinator+TileLayer.swift`.
    var tileLayer: TileLayer?

    /// Where the layer's squares come from, or `nil` for a launch that may
    /// fetch none — every suite. Compared by identity.
    var hikingRouteSquares: HikingRouteSquares?

    /// Observed directly by the map so the detail view's Zoom button can re-fit
    /// the route without re-rendering any view.
    var mapController: MapController

    /// Where a tap on the drawn route above goes.
    ///
    /// Handed over rather than observed, and in this direction only: the map
    /// tells it a line was tapped and it never tells the map anything. See
    /// ``DrawnRouteTap``, and ``community`` below for the same arrangement
    /// serving the shared hikes' lines.
    var drawnRouteTap: DrawnRouteTap

    /// Where a tap on the *refused* "my location" button goes — the capsule
    /// the map shows in place of MapKit's own when the hiker has said no.
    ///
    /// Handed over in the same direction and for the same reason as
    /// ``drawnRouteTap``. Which of the two buttons is on screen is a separate
    /// question, and it is read from ``locationManager`` above rather than
    /// passed here — see ``Coordinator/observeLocationAccess(_:on:)``.
    var locationAccessPrompt: LocationAccessPrompt

    /// Where a tap on the map-modes button goes — the top half of the pill
    /// the "my location" button stands in.
    ///
    /// Handed over in the same direction and for the same reason as
    /// ``locationAccessPrompt``: the tap is the map's and the sheet it opens
    /// is presented from inside the map sheet's contents. The button keeps
    /// it, as the camera pill keeps ``photoCapture``. See
    /// ``MapModesPresentation``.
    var mapModes: MapModesPresentation

    /// Whether a photo can be taken right now, and the two requests the camera
    /// pill raises. Observed directly by the map (not via SwiftUI) so pushing
    /// or popping a screen that can receive a photo shows or hides the pill
    /// without an update pass — see ``MapPhotoControlsView``.
    var photoCapture: PhotoCaptureController

    /// Where the open hike's photos were taken. Observed directly by the map
    /// (not via SwiftUI) so taking, importing or deleting one redraws MapKit's
    /// annotations rather than this view — see ``PhotoMapPinController``.
    var photoPins: PhotoMapPinController
    /// The open hike's marked places, drawn as pins. Observed directly for the
    /// reason ``photoPins`` is — see ``TrailPlacePinController``.
    var placePins: TrailPlacePinController

    /// Whether a trail can be made right now, and the line being drawn if one
    /// is. Observed directly by the map (not via SwiftUI) so putting a point
    /// down moves MapKit and nothing else — see ``TrailDraftController``.
    var trailMaker: TrailDraftController

    /// Whether a recording is live, and the request the record button under
    /// the maker's raises. Observed directly by the map (not via SwiftUI) so
    /// a recording starting turns the button red and re-renders nothing — see
    /// ``RecordingEntry``.
    var recordingEntry: RecordingEntry
    /// The recording's or the walk's controls, at the foot of the leading
    /// column while their own screen is not in front — see
    /// ``MapActivityCapsule``. Optional so the map's suite can build a map
    /// without a recorder behind it.
    var activityCapsule: MapActivityCapsule?

    /// Told where the map came to rest, so community results can follow the
    /// map without any SwiftUI body reading the region.
    ///
    /// Handed over rather than observed, and in this direction only: the
    /// browser never tells the map anything. A region reaches it on every
    /// settle and is dropped by ``CommunityQueryPolicy`` unless it is worth a
    /// request — see ``CommunityBrowser/regionDidSettle(_:)``, which is a
    /// stored property write and a comparison while browsing is off.
    var community: CommunityBrowser

    /// Told where the map came to rest, so the search field's suggestions and
    /// a typed Return are both answered near the map rather than globally.
    ///
    /// Handed over rather than observed, in this direction only, for the same
    /// reason ``community`` is — see ``SearchCompleter/regionDidSettle(_:)``.
    var searchCompleter: SearchCompleter

    /// Every other hike in the library, drawn faded beneath the selected one.
    /// Observed directly by the map (not via SwiftUI) so a line landing adds
    /// it to MapKit and re-renders no view — see ``LibraryLines``.
    var libraryLines: LibraryLines

    /// The walk under way, whose time left stands on its line. Observed
    /// directly by the map (not via SwiftUI) so a matched fix slides the
    /// bubble and re-renders no view — see `MapCoordinator+WalkTimeLeft.swift`.
    /// `nil` in a suite that is not about walks.
    var walk: TrailWalkSession?
    /// The junction warnings, whose button stands on the map's leading edge
    /// while a walk is under way. Observed directly, as ``walk`` is — see
    /// `MapCoordinator+JunctionButton.swift`. `nil` in a suite that is not
    /// about them.
    var junctionGuide: JunctionGuide?
    /// *Offline Maps*' country outlines. Observed directly, as the places'
    /// pins are — see `MapCoordinator+CountryOutlines.swift`. `nil` in a
    /// suite that is not about them.
    var countryOutlines: OfflineCountryOutlines?
    /// The trim *Edit Route* has under way. Observed directly, so a handle
    /// dragged along the line re-renders no view — see `MapRouteTrim.swift`.
    /// `nil` in a suite that is not about it.
    var routeTrim: RouteTrimPreview?
    /// Told when the map turns to follow the hiker, which makes them what
    /// the weather badge is about. Handed over in the direction
    /// ``drawnRouteTap`` is — see ``Coordinator/focusWeather(following:hikerAt:)``.
    /// `nil` in a suite that is not about it.
    var weatherFocus: WeatherFocus?

    /// How far the landscape side panel reaches in from the leading edge, or
    /// zero in portrait where there is no panel and the sheet is over the map
    /// instead.
    ///
    /// Spent on the layout guide the map's own controls hang off — see
    /// ``applySidePanelInset(_:)`` — so the credit line and the camera pill
    /// sit beside ``MapSidePanel`` rather than behind it, while the map itself
    /// stays full-bleed underneath. It is a guide rather than an inset on the
    /// map because `additionalSafeAreaInsets` belongs to `UIViewController`
    /// and this map is a `UIView`; and it is passed down rather than derived
    /// here because what reaches `MKMapView.safeAreaInsets` comes from the
    /// window, which knows nothing about a panel SwiftUI drew over it.
    ///
    /// A rotation is the only thing that changes it, so unlike the reference
    /// types above it is a plain value compared in `==` below.
    var sidePanelInset: CGFloat = 0
    /// Whether ``MapSidePanel`` has widened over the whole map for a photo
    /// viewer, which takes the map out of VoiceOver's reach.
    ///
    /// The map is still drawn underneath, so without this the credit line,
    /// the camera pill and every pin behind the photograph stay reachable.
    /// They are UIKit subviews, so it is UIKit's own
    /// `accessibilityElementsHidden` that is set, on the map they hang off.
    /// A plain value for the reason ``sidePanelInset`` is — it moves when a
    /// viewer is pushed or popped.
    var isCoveredByPanel = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Internal rather than private so `MapCoordinatorTests` can drive the two
    /// entry points SwiftUI drives — building the map and updating it — against
    /// a real `MKMapView`. Everything below them stays private.
    func makeMapView(_ coordinator: Coordinator) -> MKMapView {
        // Runs once per MKMapView creation — if it repeats, something is
        // destroying the representable's identity (e.g. an `.id()` upstream
        // churning), which throws away all MapKit state, not just SwiftUI's.
        let mapView = MKMapView()
        mapView.delegate = coordinator
        mapView.showsUserLocation = true
        // Every point of interest is shown — but by the configuration that
        // `applyTileSource(to:_:)` installs, not here: a new configuration
        // replaces the filter rather than keeping it. See ``SystemMapStyle``.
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
        coordinator.community = community
        coordinator.searchCompleter = searchCompleter
        coordinator.drawnRouteTap = drawnRouteTap
        coordinator.locationAccessPrompt = locationAccessPrompt
        coordinator.weatherFocus = weatherFocus
        // The map asks the community question and now draws its answer too —
        // see `MapCommunityAnnotations.swift`. Observed here rather than handed
        // down, so a nearby result landing moves MapKit's annotations and no
        // SwiftUI view.
        coordinator.observeCommunityPins(community, on: mapView)
        // And where the open preview's photographs were taken, which is the
        // half of a shared hike's pictures the strip on the sheet cannot say —
        // see `MapCommunityPhotoAnnotations.swift`.
        coordinator.observeCommunityPhotoPins(community, on: mapView)
        // And where they go, which is the half a pin cannot say — see
        // `MapCommunityRoutes.swift`. The recognizer goes on with them: MapKit
        // hit-tests annotations and never overlays, so without it every line
        // here — theirs and the hiker's own — would be scenery. One
        // recognizer answers for both; see `MapCoordinator+RouteTap.swift`.
        coordinator.observeCommunityRoutes(community, on: mapView)
        // And the hiker's own hikes, over those and under the selected one —
        // see `MapLibraryLines.swift`. The same recognizer answers for them.
        coordinator.observeLibraryLines(libraryLines, recording: recordingEntry, on: mapView)
        // And the walk's time left, on the walked hike's line — see
        // `MapCoordinator+WalkTimeLeft.swift`.
        if let walk { coordinator.observeWalkTimeLeft(walk, on: mapView) }
        #if canImport(UIKit)
        coordinator.installRouteTap(on: mapView)
        // And the press that moves a point already down. A separate
        // recognizer rather than more of the one above, because it answers a
        // different gesture and begins only over one of the maker's own pins —
        // see `MapTrailDraftDrag.swift`.
        coordinator.installTrailDraftDrag(on: mapView)
        // And the press that drops a pin, which begins everywhere the one
        // above does not — see `MapTrailDraftSelection.swift`.
        coordinator.installTrailDraftPinDrop(on: mapView)
        #endif

        // Raster tiles from the selected provider, replacing Apple's base map.
        applyTileSource(to: mapView, coordinator)
        // And the hiking routes over them, when they are switched on.
        applyTileLayer(to: mapView, coordinator)

        addControls(to: mapView, coordinator)

        // After `addControls`, deliberately: the pill's first visibility pass
        // needs the view to exist, or a screen that is already offering one
        // when the map is built (a restored selection, a widget deep link)
        // leaves it hidden until the *next* availability change.
        coordinator.observePhotoControls(photoCapture)
        // And the pill that takes turns with it in the same slot, for the same
        // reason: a map built while the sheet already has nothing pushed has
        // to offer the maker on this first pass rather than waiting for a
        // navigation that may not come.
        // The record button in that pill comes with it, so a map rebuilt
        // mid-recording draws it red at once.
        coordinator.observeTrailDraftControls(trailMaker, recording: recordingEntry)
        // And the capsule under them, while a recording or a walk is under
        // way and its own screen is not in front.
        if let activityCapsule { coordinator.observeActivityCapsule(activityCapsule) }
        // The line and its numbered pins, which are drawn only while the
        // maker's screen is up — including on a map rebuilt underneath one, as
        // a rotation rebuilds it.
        coordinator.observeTrailDraft(trailMaker, on: mapView)
        // And its colours, in whichever way the *Color By* control every hike
        // shares is set.
        coordinator.observeTrailDraftShading(trailMaker, coloring: routeShading, on: mapView)
        // After `addControls` for the same reason: this decides which of the
        // two buttons in the tracking capsule is on screen, and neither
        // exists until that call has run. A map built by a hiker who refused
        // location months ago has to draw the refused one on this first pass
        // — there is no authorization change coming to prompt a second.
        #if canImport(UIKit)
        coordinator.observeLocationAccess(locationManager, on: mapView)
        #endif
        // The same, for the same reason: a map rebuilt while an offer is
        // standing has to draw it on this first pass rather than waiting for
        // the next settle.
        coordinator.observeAreaPrompt(community)
        // And the maker's own pill, for the same reason: a map rebuilt while
        // the maker is open — a rotation does exactly that — has to draw it on
        // this first pass rather than waiting for a navigation that will not
        // come.
        coordinator.observeTrailPointSearch(trailMaker)
        // And *Places Around Trail*'s pale pins and pill, for the same reason.
        coordinator.observePlacesAround(placePins.around, on: mapView)
        // And the junction warnings button, for the same reason: a map
        // rebuilt mid-walk has to offer it on this first pass.
        #if os(iOS)
        if let junctionGuide { coordinator.observeJunctionGuide(junctionGuide) }
        if let countryOutlines { coordinator.observeCountryOutlines(countryOutlines, on: mapView) }
        #endif
        // And a trim's handles, for the same reason: a turn of the phone
        // rebuilds the map under *Edit Route*.
        if let routeTrim { coordinator.observeRouteTrim(routeTrim, on: mapView) }

        return mapView
    }

    /// Rebuilds the tile overlay when the selected provider changes, and removes
    /// it entirely when the selection is one of MapKit's own maps — whose
    /// configuration it applies in the overlay's place. No-op while the same
    /// base is already installed, so unrelated updates don't churn it.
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
        // The chrome on this map follows the *map*, not the interface.
        //
        // Every raster provider here is light-styled at every hour —
        // `openStreetMap`, `stadiaOutdoors`, `stamenTerrain` and
        // `thunderforestOutdoors` all draw a light page in either appearance —
        // so in dark mode the controls over them were resolving dark against
        // light tiles. The tracking button's glass came out mid-grey with a
        // white arrow on it, 2.25:1, and the camera and *Search this area*
        // pills did the same.
        // Forcing the light appearance for as long as those tiles are drawn
        // puts every control back on the side of the contrast it was designed
        // for: 17.5:1 for that arrow, measured. `openHikesDark` is the other
        // way round, a dark page at every hour, so its controls are forced
        // dark by the same argument (`MapChrome`).
        //
        // `.unspecified` for the system base map, and that is the whole reason
        // this is decided here rather than once at build time: `appleMaps` is
        // the one provider that *does* turn over with the appearance, so it is
        // also the one whose chrome should. `appleSatellite` draws dark
        // imagery at every hour, and its chrome follows the phone all the
        // same, as Apple Maps' does, rather than being forced dark.
        mapView.overrideUserInterfaceStyle = base.chrome.interfaceStyle
        #endif

        // Before the early return below: the system base map is a change of
        // credit too — MapKit draws its own **Legal** link, so ours has to go
        // away rather than keep crediting a provider that is no longer drawn.
        //
        // And the camera pill above it has to close the gap the line leaves
        // behind, which is the one thing here that is not Auto Layout's own
        // doing — see ``MapView/Coordinator/applyCreditLineClearance()``.
        #if os(iOS)
        coordinator.attributionView?.update(with: drawnAttribution)
        coordinator.applyCreditLineClearance()
        #endif

        if let existing = coordinator.tileOverlay {
            mapView.removeOverlay(existing)
            coordinator.tileOverlay = nil
            // Its view no longer needs holding: Apple's map draws no tiles to
            // let the ceiling down, and the next overlay measures its own.
            existing.cache.forgetDrawnTiles()
        }

        // Set on the map that is already there rather than by building a new
        // one: a configuration is a property MapKit applies live, and a new
        // `MKMapView` would throw away the camera, every overlay and every
        // observation made on this one. Tiles picked while the map is tilted
        // go straight onto the terrain — see
        // `MapCoordinator+TerrainUnderTiles.swift`.
        coordinator.tilesOnTerrain = SystemMapStyle.tilesDrawOnTerrain(atPitch: mapView.camera.pitch)
        mapView.preferredConfiguration = switch base {
        case let .system(style): style.configuration
        case .tiles: SystemMapStyle.underTiles(onTerrain: coordinator.tilesOnTerrain)
        }

        // No overlay at all, rather than an empty one: `canReplaceMapContent`
        // is what hides Apple's base map, so simply leaving it off is what
        // shows it — and with nothing installed, no tile is ever requested,
        // fetched, decoded, cached or auto-saved. That is the whole of the
        // saving this option exists for.
        guard let tileSource else {
            #if DEBUG
            Self.logger.debug("Removed tile overlay; drawing the system base map")
            #endif
            return
        }

        let overlay = TileOverlay(providerID: tileSource.providerID, urlTemplate: tileSource.urlTemplate)
        // The two below are `MKTileOverlay`'s own properties, so they stay
        // assignments; like `providerID` they're set before the overlay is
        // handed to MapKit, and never touched again afterwards.
        overlay.canReplaceMapContent = true
        overlay.maximumZ = tileSource.maximumZ
        // Below the route line, which is also added at `.aboveLabels`.
        mapView.insertOverlay(overlay, at: 0, level: .aboveLabels)
        coordinator.tileOverlay = overlay
        #if DEBUG
        Self.logger.debug("Installed tile overlay for \(key, privacy: .public)")
        #endif
    }

    /// Enables MapKit's standard controls. Compass and scale are built-in flags;
    /// the "my location" button, the map-modes button it shares a pill with
    /// and the 2D button over them have no flag on iOS, so they're added as
    /// subviews — and so is the camera pill facing them across the map.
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
        // The bottom is pinned to the map's top (full-screen space) so its constant
        // is a global Y that the sheet observation drives as the sheet is dragged.
        let bottom = glass.bottomAnchor.constraint(equalTo: mapView.topAnchor, constant: initialTrackingButtonY)
        coordinator.trackingBottomConstraint = bottom

        let guide = makeControlsGuide(in: mapView, coordinator)
        // Against the safe area, until the map says the system keeps a column
        // beyond it — see `MapTrailingBarColumn.swift`.
        coordinator.trackingPillPlacement = TrackingPillPlacement(of: glass, on: mapView, alignedTo: guide)
        bottom.isActive = true
        // And the 2D button standing on the pill, there only while the map
        // is tilted — see `MapCoordinator+FlattenButton.swift`.
        addFlattenButton(to: mapView, coordinator, above: glass)

        // The credit line first: the camera pill is constrained against it
        // rather than against a constant of its own, so it has to exist by the
        // time the pill's constraints are made.
        addAttribution(to: mapView, coordinator, alignedTo: guide)
        // Before the two pills, which stand on it while it is up — see
        // `MapCoordinator+ActivityCapsule.swift`.
        if let activityCapsule {
            addActivityCapsule(activityCapsule, to: mapView, coordinator, alignedTo: guide, beside: glass)
        }
        addPhotoControls(to: mapView, coordinator, alignedTo: guide)
        addTrailDraftControls(to: mapView, coordinator, alignedTo: guide)
        addAreaSearchControl(to: mapView, coordinator, alignedTo: guide)
        // The maker's own, in the same strip. Only one of the two is ever
        // visible — see `MapTrailPointSearchControl.swift`.
        addTrailPointSearchControl(to: mapView, coordinator, alignedTo: guide)
        // And *Places Around Trail*'s, the third — see `TrailPlacesAround.swift`.
        addPlacesAroundSearchControl(to: mapView, coordinator, alignedTo: guide)
        // And the junction warnings button, standing on whichever of the two
        // pills above is up — so after both.
        addJunctionButton(to: mapView, coordinator, alignedTo: guide)
        // Replaces the placeholders above with real positions as soon as the
        // map has a height to measure against, and again whenever that height
        // changes — see `MapLayoutObserver.swift`.
        coordinator.applySheetTop(on: mapView)
        addLayoutObserver(to: mapView, coordinator)
        #endif
    }

    #if os(iOS)

    /// The credit line, on the leading edge just above the sheet, riding it
    /// exactly as the "my location" button and the camera pill do. It stays on
    /// the map rather than moving into the sheet, as the providers' terms
    /// require. See ``MapAttributionView``.
    ///
    /// The bottom-most of the three things on this edge, and the one the
    /// others are measured from: the camera pill hangs off its top edge — see
    /// ``addPhotoControls(to:_:alignedTo:)`` — so the column is built by Auto
    /// Layout rather than by arithmetic that would have to be redone every
    /// time the line wrapped or the reader's text size moved.
    ///
    /// Its bottom is the same driven Y the tracking button's is, written by
    /// ``MapView/Coordinator/applySheetTop(on:)``, which is what makes the
    /// notice and the controls one row rather than three views that happen to
    /// agree. It takes that call's fade as well: past the middle detent the
    /// sheet is over this part of the map, and a credit drawn behind a sheet
    /// is not a credit anybody is reading.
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
        // Against the map's own top edge, like the two controls: the constant
        // is a global Y, and the map ignores the safe area, so it is the same
        // space ``SheetMetrics`` reports its own in. A placeholder until
        // `applySheetTop(on:)` has a height to measure against.
        let bottom = attribution.bottomAnchor.constraint(
            equalTo: mapView.topAnchor,
            constant: initialAttributionY
        )
        coordinator.attributionBottomConstraint = bottom

        NSLayoutConstraint.activate([
            bottom,
            // The same inset the camera pill takes, so the notice and the
            // control above it share an edge. Against the guide rather than
            // the map, which are the same thing in portrait and are not in
            // landscape, where the map's edge is under the notch and the side
            // panel takes this edge. A credit the reader cannot see is not a
            // credit.
            attribution.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: Self.controlInset
            ),
            // A ceiling rather than a width: the line is as wide as its
            // credits need and no wider, but a provider that names three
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
    /// The camera pill, on the leading edge directly above the credit line and
    /// sharing its edge, so the two read as one stack rather than as a control
    /// and a notice that happen to be near each other.
    ///
    /// Constrained against the line rather than given a driven constant of its
    /// own, which is what keeps the gap between them exactly
    /// ``creditLineSpacing`` through everything that changes the line's height:
    /// a provider that names three parties and wraps onto a second row, and the
    /// reader's own text size. The line's bottom is the one number the sheet
    /// drives — see ``MapView/Coordinator/applySheetTop(on:)`` — and this rides
    /// it for free.
    ///
    /// The second constraint is the case where there is nothing to credit: the
    /// system base map, whose one credit MapKit draws its own **Legal** link
    /// for. A hidden view still takes part in Auto Layout, so hanging off its
    /// top would park the pill a credit line's height above the sheet with
    /// nothing drawn in between. Swapping to the line's *bottom* edge closes
    /// that gap exactly, and ``MapView/Coordinator/applyCreditLineClearance()``
    /// is what picks between the two.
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
        // Starts out of the way: `observePhotoControls` decides on the first
        // pass whether there is anything to photograph, and a pill that
        // flashed in before it answered would be visible on the search screen.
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

    /// How far the map's floating controls sit in from its safe area.
    ///
    /// Spent on MapKit's own compass and scale as well — see
    /// ``applyBuiltInControlMargins(to:)`` — so the controls this file adds
    /// and the ones the framework draws read as one set rather than two.
    /// Internal for that call and for the test that measures it.
    static let controlInset: CGFloat = 12

    #if os(iOS)
    /// The gap between the pill in the leading-edge slot and the credit line
    /// under it.
    ///
    /// Smaller than the inset above, on purpose: this is the space *inside*
    /// one stack of leading-edge chrome, not the space between that chrome and
    /// the edge of the map. Eight rather than the four it was, since the
    /// record button moved to the bottom of that stack: a thumb reaching for
    /// it should not land on a credit.
    static let creditLineSpacing: CGFloat = 8
    #endif

    /// Draws the current route (if any) and fits the map to it. No-op while the
    /// same route is already shown, so unrelated view updates don't re-zoom.
    ///
    /// The same route means the same line, not only the same hike: *Edit
    /// Route*, filled heights and mirroring all replace a hike's line under
    /// its id, and the polyline, the points a tap is tested against, the
    /// cut at its pauses and its coloured stretches must all follow (#1228).
    /// Only a new hike is fitted to. A new line for the hike already on
    /// screen is redrawn where the hiker is looking, because it can arrive
    /// from another device at any moment — mid-pan included — and a line
    /// whose heights were filled in has not moved at all.
    private func updateRoute(_ mapView: MKMapView, _ coordinator: Coordinator) {
        let isNewHike = coordinator.routeID != route?.id
        guard isNewHike || coordinator.routeRevision != route?.revision else { return }
        coordinator.routeID = route?.id
        coordinator.routeRevision = route?.revision
        // The library draws every hike but the one drawn here — see
        // `MapLibraryLines.swift`. Asked on every way out below, a route
        // taken away included.
        coordinator.applyLibraryLines(on: mapView)
        // The walk's time left stands on the walked hike's line alone — see
        // `MapCoordinator+WalkTimeLeft.swift` — so it follows the selection.
        coordinator.applyWalkTimeLeft(on: mapView)

        if let existing = coordinator.routeOverlay {
            mapView.removeOverlay(existing)
            coordinator.routeOverlay = nil
            // With the line, because a tap hit-tests these points and a route
            // that is no longer drawn must not still be tappable.
            coordinator.routeCoordinates = []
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
            // The stretches kept for this hike may have been measured along
            // the line just taken off. Asked again rather than trusted, the
            // shading hands the new line only stretches measured along it.
            coordinator.applyRouteShading(routeShading)
        }

        guard let route, route.coordinates.count > 1 else { return }

        // The line's colour and width aren't read here: `observeRouteStyle`
        // keeps `coordinator.routeTint`/`routeWidth` current, and `rendererFor`
        // takes the new polyline's style from those.
        let polyline = MKPolyline(coordinates: route.coordinates, count: route.coordinates.count)
        coordinator.routeOverlay = polyline
        // Kept alongside so a tap can be answered without reading them back
        // out of MapKit — see ``MapView/Coordinator/routeCoordinates``.
        coordinator.routeCoordinates = route.coordinates
        // Before the overlay goes on, because MapKit asks for its renderer
        // from that call on.
        coordinator.cutRoute(route)
        if let ground = coordinator.groundOverlay {
            // Above the library's lines and the shared hikes' when any are
            // drawn, rather than above the tiles they are anchored on: all of
            // them sit in this level, and naming the tile overlay here would
            // slide this line underneath theirs. The topmost of them is the
            // open preview's line, which `MapCommunityRoutes.swift` puts over
            // the library, then the library, which `MapLibraryLines.swift`
            // puts over the faded shared lines.
            let below: any MKOverlay = coordinator.communityRoutes.last(where: \.line.isPreviewed)?.polyline
                ?? coordinator.libraryMap.overlay
                ?? coordinator.communityRoutes.last?.polyline
                ?? ground
            mapView.insertOverlay(polyline, above: below)
        } else {
            mapView.addOverlay(polyline, level: .aboveLabels)
        }
        addInferredOverlays(route, on: mapView, coordinator, above: polyline)
        // Above the inferred stretches rather than above the line, because
        // `insertOverlay(_:above:)` inserts *just* above what it is given: two
        // calls naming the same base would stack the second one under the
        // first.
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

    /// Keeps the map's own controls clear of ``MapSidePanel``.
    ///
    /// The guide the controls hang off is pulled in from the leading edge by
    /// the panel's width, which moves the credit line and the camera pill —
    /// both aligned to it — out from behind the panel in one write, and leaves
    /// the map itself full-bleed underneath. The tracking button is on the
    /// trailing edge and does not move; nothing is there.
    ///
    /// Directional anchors already mirror the inset in a right-to-left layout.
    /// Written only when it changes, since a constraint write requests layout.
    private func applySidePanelInset(_ coordinator: Coordinator) {
        #if canImport(UIKit)
        coordinator.sidePanelInset = sidePanelInset
        // These anchors are already directional: positive leading moves into
        // the safe area in either direction. Mirroring again moves the wrong edge.
        if coordinator.controlsLeadingConstraint?.constant != sidePanelInset {
            coordinator.controlsLeadingConstraint?.constant = sidePanelInset
        }
        #endif
    }

    func update(_ mapView: MKMapView, _ coordinator: Coordinator) {
        // Runs on every SwiftUI-driven update pass, whether or not any of the
        // steps below actually change anything, so each of them has to be free
        // when nothing it reads has moved.
        applySidePanelInset(coordinator)
        #if os(iOS)
        if mapView.accessibilityElementsHidden != isCoveredByPanel {
            mapView.accessibilityElementsHidden = isCoveredByPanel
        }
        applyBuiltInControlMargins(to: mapView)
        #endif
        applyTileSource(to: mapView, coordinator)
        applyTileLayer(to: mapView, coordinator)
        updateRoute(mapView, coordinator)
        // Restyling the line is deliberately absent: `observeRouteStyle` applies
        // tint and width straight from `routeStyle`, so a colour or width drag
        // never has to reach this method — which only runs when SwiftUI
        // re-renders, and that is the cost the arrangement exists to avoid.
        //
        // Idempotent — only the first call (after `updateRoute` above has set
        // `routeID`) actually starts the location tracking; see
        // `Coordinator.observeLocation`.
        coordinator.observeLocation(locationManager, on: mapView)
        // Only reapplies when the geometry the row is measured from moved —
        // here, the side panel's inset and the base map, both written above.
        // The map's own size reaches the same call from ``MapLayoutObserver``,
        // since a size that changes with no input of this view never gets
        // here.
        // `sheetMetrics.topY` changes are already tracked at full frame rate
        // by `observeSheetMetrics`'s own observation, so redoing it here
        // unconditionally would just repeat that work on every one of this
        // method's (frequent, often no-op) calls.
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

// A same-file extension for the reason the comparison below is one: the
// struct's body is at `type_body_length`'s limit, and these read its private
// members.
extension MapView {
    /// Puts the hiking-route layer on, takes it off, and credits it either
    /// way. No-op while nothing about it changed.
    private func applyTileLayer(to mapView: MKMapView, _ coordinator: Coordinator) {
        guard coordinator.applyTileLayer(tileLayer, squares: hikingRouteSquares, on: mapView) else { return }
        #if os(iOS)
        // A layer over Apple's map is the one case where the line comes back
        // although the map's own credit is MapKit's: the layer's are owed
        // whatever it is drawn over.
        coordinator.attributionView?.update(with: drawnAttribution)
        coordinator.applyCreditLineClearance()
        #endif
    }

    /// Everything the line on the map has to credit: the selected map's
    /// parties, then the layer's, each once — see
    /// ``TileAttribution/drawn(base:layer:)``.
    private var drawnAttribution: TileAttribution? {
        TileAttribution.drawn(base: base.tileSource?.attribution, layer: tileLayer?.attribution)
    }
}

// MARK: - The route's qualified stretches

// Moved out of the struct for the reason the hiking-route layer is: its
// body is at `type_body_length`'s limit. A same-file extension, so
// `updateRoute` still reaches these as private.
extension MapView {
    /// Overlays the stretches that were inferred rather than measured, on top
    /// of the solid line they belong to.
    ///
    /// Drawn over rather than instead of the route: the solid line stays
    /// continuous underneath, so the dashes read as a qualification of the
    /// route rather than as a hole in it, and nothing has to be spliced out of
    /// the geometry the rest of the map is fitted and scrubbed against.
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

    /// Overlays the stretches the recording was paused across, in the gaps
    /// the route line leaves for them.
    ///
    /// The line is cut at each pause rather than drawn under the dots
    /// (#1034): a paused leg is not trail (#962), and with the solid line
    /// beneath, a drive between two walked pieces read as trail with faint
    /// dots on it. The overlay itself is still the whole route, so the
    /// geometry the map fits and the chart scrubs against stays one line —
    /// only its stroke has gaps. See `DirectionalPolylineRenderer+Pauses.swift`.
    /// A pause and a lost signal can both fall on the same walk, and this
    /// goes on last so a stretch that is somehow both shows the pause — the
    /// stronger statement, since it says why nothing was recorded.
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

// A same-file extension rather than more of the struct above, for the reason
// `OpenHikesView`'s own relocations take one: `type_body_length` is a limit on
// a body and an extension is not one. Nothing about this comparison belongs
// anywhere else.
extension MapView {
    /// Lets `.equatable()` skip `updateUIView` when nothing actually changed —
    /// without it, SwiftUI calls `updateUIView` on every ancestor body pass
    /// that touches this view's transaction (e.g. the sheet's per-frame drag
    /// updates), even though `routeStyle`/`highlight`/`sheetMetrics`/
    /// `mapController`/`locationManager` are deliberately observed outside
    /// SwiftUI for exactly that scenario. Those controller models are reference types the
    /// parent always hands down as the same instance, so identity comparison is
    /// correct: their *contents* changing on their own is not a reason to
    /// re-run `updateUIView`.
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
            && lhs.isCoveredByPanel == rhs.isCoveredByPanel
    }
}

#if os(iOS)
private extension MapView {
    // Moved out of the struct for the reason the route's stretches were:
    // its body is at `type_body_length`'s limit.
    /// Where MapKit's *own* controls — the compass and the scale — are allowed
    /// to sit.
    ///
    /// They are not subviews this file adds and cannot be constrained; MapKit
    /// lays them out against the map's layout margins, which default to the
    /// system's 8 points on a view that fills the window. That put the scale
    /// hard against the top edge, and in landscape behind ``MapSidePanel`` as
    /// well — where the panel starts at the leading edge the scale is drawn on.
    ///
    /// The scale is the one control here with no second chance to be noticed:
    /// `showsScale` is adaptive, so it appears only while the hiker is
    /// pinching and fades again, and a reference distance that is only ever
    /// drawn under a panel is a reference distance the map does not have.
    ///
    /// `insetsLayoutMarginsFromSafeArea` stays on, so what is set here is a
    /// floor rather than a position: the effective margin on each edge is this
    /// or the device's own safe area, whichever is larger. That is why the top
    /// is a small gap rather than a guess at a notch — portrait keeps the safe
    /// area it already had, and landscape, where the top inset is nothing,
    /// gains the gap.
    ///
    /// The leading margin carries the panel for the same reason
    /// ``makeControlsGuide(in:_:)`` does. It is spent without the safe area
    /// added on top, unlike ``MapView/Coordinator/fit(_:on:animated:)``, because
    /// this one is a floor and the panel's width is already wider than any
    /// device's side inset.
    private func applyBuiltInControlMargins(to mapView: MKMapView) {
        let margins = NSDirectionalEdgeInsets(
            top: Self.controlInset,
            leading: sidePanelInset + Self.controlInset,
            bottom: Self.controlInset,
            trailing: Self.controlInset
        )
        // Written only when it changes: a margin write invalidates the map's
        // layout, and this runs from `update` — the one view here that cannot
        // afford a free layout pass.
        guard mapView.directionalLayoutMargins != margins else { return }
        mapView.directionalLayoutMargins = margins
    }

    /// The safe area the map's own controls are aligned to, which is the
    /// device's own until a ``MapSidePanel`` takes the leading edge.
    ///
    /// The leading constraint is kept so the panel's width can be spent on
    /// it later; the other three edges stay against the device's safe area.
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
