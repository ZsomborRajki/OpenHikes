//
//  TrailPlacesAround.swift
//  OpenHikes
//
//  *Places Around Trail* and *Places Nearby*, as the map sees them: the places
//  found near a hike that are not on it yet, *Search This Area*, and the press
//  that puts a place of the hiker's own anywhere on the map.
//
//  A found place is the kind's own balloon at half strength, so what is on the
//  trail and what could be are told apart. A tap on one opens its card, never a
//  callout.
//
//  A claim is held by a token, for the reason `MapTrailPlacePins.swift` gives.
//

import CoreLocation
import MapKit
import Observation
import OpenHikesData
import OpenHikesShared

@MainActor
@Observable
final class TrailPlacesAround {
    struct Handlers {
        /// A pale pin was tapped: open that place's card.
        var select: (UUID) -> Void
        var searchArea: () -> Void
        var dropPin: (CLLocationCoordinate2D) -> Void
    }

    /// *Search This Area* for these screens. A finder of its own, because the
    /// maker's is told once what to do with an answer, but on the maker's
    /// source and switches: one gate on Overpass and one set of kinds,
    /// app-wide.
    let finder: TrailPointFinder

    /// Whether the screen is up, which raises the pill and lets a press drop a
    /// pin.
    private(set) var isActive = false

    /// The found places not on the hike. Observed by the map, so a search
    /// landing redraws annotations and no SwiftUI view.
    private(set) var candidates: [TrailPlaceRow] = []

    /// How often the hiker has moved the map, or picked a spot on it. Only ever
    /// compared with an earlier count, by *Places Nearby*, which must not move
    /// a map the hiker has moved since it opened. The app's own moves are not
    /// counted, nor those a turn or a fix the map follows makes.
    @ObservationIgnored private(set) var hikerMoves = 0

    @ObservationIgnored private var activeToken: Int?
    @ObservationIgnored private var nextToken = 0
    @ObservationIgnored private var handlers: Handlers?

    init(finder: TrailPointFinder = TrailPointFinder()) {
        self.finder = finder
    }

    /// Whether this launch can search at all. `false` under tests, and with
    /// every kind switched off.
    var canSearch: Bool { finder.isAvailable && !finder.filter.shown.isEmpty }

    @discardableResult func attach(_ handlers: Handlers) -> Int {
        nextToken += 1
        activeToken = nextToken
        self.handlers = handlers
        isActive = true
        return nextToken
    }

    func show(_ rows: [TrailPlaceRow], token: Int) {
        guard activeToken == token else { return }
        candidates = rows
    }

    /// Withdraws the pins, the pill, the press and where the finder's answers
    /// go, unless another screen has already claimed them. Without the last, a
    /// screen popped off the stack would live on there until the next one
    /// claimed the map.
    func detach(token: Int) {
        guard activeToken == token else { return }
        activeToken = nil
        handlers = nil
        finder.clear()
        finder.onFound(nil)
        candidates = []
        isActive = false
    }

    @discardableResult func select(_ placeID: UUID) -> Bool {
        guard isActive, let handlers, candidates.contains(where: { $0.id == placeID }) else { return false }
        handlers.select(placeID)
        return true
    }

    func searchVisibleArea() {
        guard isActive, finder.canSearch else { return }
        handlers?.searchArea()
    }

    /// A press and hold on open map. Answers whether the screen took it.
    @discardableResult func dropPin(at coordinate: CLLocationCoordinate2D) -> Bool {
        guard isActive, let handlers else { return false }
        hikerDidMoveMap()
        handlers.dropPin(coordinate)
        return true
    }

    func hikerDidMoveMap() { hikerMoves += 1 }
}

// MARK: - The map's half

/// What the map holds for *Places Around Trail*: see
/// ``MapView/Coordinator/placesAroundMap``.
struct PlacesAroundMapState {
    var annotations: [TrailPlaceAnnotation] = []
    /// Whether the screen has the strip at the top of the map, which the
    /// Community tab's pill gives way to: see
    /// ``MapView/Coordinator/withdrawAreaSearchForPlacesAround(_:)``.
    var isBrowsing = false
    weak var around: TrailPlacesAround?

    #if canImport(UIKit)
    weak var searchControl: MapAreaSearchView?
    #endif
}

extension MapView.Coordinator {
    func observePlacesAround(_ around: TrailPlacesAround, on mapView: MKMapView, animated: Bool = false) {
        placesAroundMap.around = around
        showPins(around.candidates, in: \.placesAroundMap.annotations, on: mapView) { pin, row in
            pin.matches(row)
        } make: { row in
            TrailPlaceAnnotation(row: row, belongsToDraft: false, isCandidate: true)
        }
        applyPlacesAroundSearchVisibility(animated: animated)
        reobserving(self, mapView, around) {
            _ = around.candidates
            _ = around.isActive
            _ = around.finder.isSearching
            _ = around.finder.searchableArea
            _ = around.finder.notice
            _ = around.finder.filter.hidden
        } onChange: { coordinator, map, model in
            coordinator.observePlacesAround(model, on: map, animated: true)
        }
    }

    /// Shows the pill while the screen is up and this launch can search. The
    /// Community tab's is withdrawn meanwhile, because both would sit in one
    /// strip.
    func applyPlacesAroundSearchVisibility(animated: Bool) {
        #if os(iOS)
        guard let control = placesAroundMap.searchControl, let around = placesAroundMap.around else { return }
        let visible = around.isActive && around.canSearch && !hasOpenCallout
        withdrawAreaSearchForPlacesAround(around.isActive)
        control.isSearching = around.finder.isSearching
        control.isEnabled = around.finder.canSearch
        control.notice = visible ? around.finder.notice?.caption : nil
        control.fadeMapControl(visible: visible, restingAlpha: 1, animated: animated)
        #endif
    }

    #if canImport(UIKit)
    /// Counts a move the hiker's own hand makes. MapKit does not say whose a
    /// move is, but only a hand has one of its recognizers at work as the move
    /// begins, and they are on the map or the view just inside it.
    func notePlacesAroundMove(of mapView: MKMapView) {
        let isByHand = ([mapView] + mapView.subviews).contains { view in
            view.gestureRecognizers?.contains { [.began, .changed, .ended].contains($0.state) } == true
        }
        if isByHand { placesAroundMap.around?.hikerDidMoveMap() }
    }
    #endif

    func selectPlaceCandidateAnnotation(_ place: TrailPlaceAnnotation, on mapView: MKMapView) -> Bool {
        // An annotation left selected swallows the next tap on it.
        mapView.deselectAnnotation(place, animated: false)
        if placesAroundMap.around?.select(place.place.id) == true {
            HapticMoment.targetHit.play()
        }
        return true
    }
}

#if os(iOS)
extension MapView {
    /// *Search This Area*, in the strip the other two share. Only one of the
    /// three is ever visible. The tap tells the finder what is on screen before
    /// it asks.
    func addPlacesAroundSearchControl(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let around = placePins.around
        let control = MapAreaSearchView(
            identifiers: .placesAround,
            onTap: { [weak coordinator, weak mapView] in
                if let coordinator, let mapView {
                    around.finder.regionDidSettle(
                        coordinator.areaSearchRegionForTap(of: mapView, within: TrailPointFinder.isWithinCeiling)
                    )
                }
                around.searchVisibleArea()
            },
            onDismissNotice: { around.finder.dismissNotice() }
        )
        placeInAreaSearchStrip(control, on: mapView, alignedTo: guide)
        coordinator.placesAroundMap.searchControl = control
    }
}
#endif
