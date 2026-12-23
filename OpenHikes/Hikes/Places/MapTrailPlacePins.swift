//
//  MapTrailPlacePins.swift
//  OpenHikes
//
//  Putting the places on the map: the draft's, from ``TrailDraft/placeRows``,
//  while a trail is being drawn, and a saved hike's, through
//  ``TrailPlacePinController``, while its screen is up.
//
//  The two are never on screen together, and still they are two arrays: one
//  array written by two observers is how a pin outlives its screen.
//
//  A claim is held by a token, because SwiftUI presents the incoming screen
//  before it tears the outgoing one down: a release checked against anything
//  else would cancel the screen that has replaced it.
//

import MapKit
import Observation
import OpenHikesData
import SwiftUI

/// The places of the hike whose screen is up, and the claim a screen holds them
/// by. The map observes this object directly, never through a SwiftUI body.
///
/// A tap on a pin opens that place's screen and never a callout: MapKit closes
/// again a moment later a callout that the tap opened.
@MainActor
@Observable
final class TrailPlacePinController {
    /// Observed by ``MapView/Coordinator``, so a hike's places arriving from
    /// CloudKit redraw annotations and no SwiftUI view.
    private(set) var rows: [TrailPlaceRow] = []

    /// What one screen's claim says. `rows` stay here while the screen's pins
    /// are off the map, so they can be put back. `placeholder` is the place
    /// ``HikePlaceAdder`` is about to add, apart because the show-places switch
    /// does not hide it.
    private struct Claim {
        var rows: [TrailPlaceRow]
        var placeholder: TrailPlaceRow?
        var opener: ((UUID) -> Void)?
    }

    /// Every screen's claim, the deepest in force: see ``ScreenClaims``.
    @ObservationIgnored private var claims = ScreenClaims<Claim>()
    /// Which of ``rows`` is the placeholder, whose pin stands in the middle of
    /// the map. Written before ``rows`` and observed beside them: *Add* can
    /// turn the placeholder into the hike's own row without the rows changing
    /// at all, and the pin still has to go.
    private(set) var placeholderID: UUID?
    /// Where the hiker has moved the placeholder to, by moving the map under
    /// its pin: see `MapPlacePlacement.swift`. The map writes it and never
    /// reads it back through observation. Keyed by the placeholder's id, so a
    /// move made for one form is never read as another's.
    private(set) var placeholderMove: HikePlaceSpot?
    /// See ``setHostScreenPresent(_:)``.
    @ObservationIgnored private var hasHostScreen = true
    /// Whether the hiker wants saved hikes' places on the map at all.
    private(set) var showsPins: Bool
    /// Where ``showsPins`` is kept, or `nil` for a choice that lives only as
    /// long as this object.
    @ObservationIgnored private let defaults: UserDefaults?

    /// *Places Around Trail*'s half of the map: see ``TrailPlacesAround``.
    @ObservationIgnored let around: TrailPlacesAround
    /// The open hike's places in order along its line, measured once per line
    /// and shared by every screen that lists or pins them.
    @ObservationIgnored let placeRows: HikePlaceRows

    init(
        defaults: UserDefaults? = nil,
        around: TrailPlacesAround = TrailPlacesAround(),
        placeRows: HikePlaceRows = HikePlaceRows()
    ) {
        self.defaults = defaults
        self.around = around
        self.placeRows = placeRows
        // Stored is the switch turned *off*, so an empty store draws the
        // places.
        showsPins = !(defaults?.bool(forKey: SettingsKey.trailPlacePinsHidden) ?? false)
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Claims the map's place pins for a screen, returning the token that
    /// withdraws them. `depth` is how deep in the sheet's stack the screen is.
    @discardableResult func attach(
        _ rows: [TrailPlaceRow],
        placeholder: TrailPlaceRow? = nil,
        depth: Int = 0,
        onOpen: ((UUID) -> Void)? = nil
    ) -> Int {
        let token = claims.attach(Claim(rows: rows, placeholder: placeholder, opener: onOpen), depth: depth)
        publish()
        return token
    }

    /// Opens the place a pin stands for, on the screen that drew it, answering
    /// whether anything could.
    @discardableResult func open(_ placeID: UUID) -> Bool {
        guard hasHostScreen, showsPins, let opener = claims.active?.payload.opener, placeID != placeholderID,
              rows.contains(where: { $0.id == placeID }) else { return false }
        opener(placeID)
        return true
    }

    /// Redraws the pins of a screen that already holds a claim.
    func update(_ rows: [TrailPlaceRow], token: Int, placeholder: TrailPlaceRow? = nil) {
        guard claims.update(token, { claim in
            claim.rows = rows
            claim.placeholder = placeholder
        }) else { return }
        publish()
    }

    /// Withdraws a screen's pins, handing the map to the claim beneath, if any.
    func detach(token: Int) {
        claims.detach(token)
        publish()
    }

    /// Takes the pins off the map while the sheet has no screen pushed that
    /// they could belong to: a pop animation runs before the leaving screen's
    /// `onDisappear`.
    func setHostScreenPresent(_ present: Bool) {
        guard hasHostScreen != present else { return }
        hasHostScreen = present
        publish()
    }

    /// Records that the map has the placeholder at `coordinate` now. A
    /// coordinate already held is dropped here, because
    /// `CLLocationCoordinate2D` is not `Equatable` and Observation would wake
    /// the form on every settle of the map.
    func movePlaceholder(to coordinate: CLLocationCoordinate2D) {
        guard let placeholderID else { return }
        let moved = HikePlaceSpot(coordinate, id: placeholderID)
        guard moved != placeholderMove else { return }
        placeholderMove = moved
    }

    /// Where the place about to be added at `spot` stands now.
    func placement(of spot: HikePlaceSpot) -> HikePlaceSpot {
        guard let placeholderMove, placeholderMove.id == spot.id else { return spot }
        return placeholderMove
    }

    /// Puts every saved hike's places on the map, or takes their pins off.
    func setShowsPins(_ shows: Bool) {
        guard showsPins != shows else { return }
        showsPins = shows
        defaults?.set(!shows, forKey: SettingsKey.trailPlacePinsHidden)
        publish()
    }

    private func publish() {
        let claimed = claims.active?.payload.rows ?? []
        let placeholder = claims.active?.payload.placeholder
        guard hasHostScreen else {
            if placeholderID != nil { placeholderID = nil }
            if !rows.isEmpty { rows = [] }
            return
        }
        var visible = showsPins ? claimed : []
        // *Add* puts the place on the hike under the placeholder's id while the
        // form is still up. From then on the hike's row is the pin, and a
        // placeholder beside it would be two pins with one id.
        let pending = placeholder.flatMap { row in visible.contains { $0.id == row.id } ? nil : row }
        if let pending { visible.append(pending) }
        if placeholderID != pending?.id { placeholderID = pending?.id }
        guard visible != rows else { return }
        rows = visible
    }
}

extension View {
    /// Draws this hike's marked places on the map while this screen is up.
    ///
    /// - Parameters:
    ///   - controller: `nil` draws nothing.
    ///   - rows: The hike's places in along-route order.
    ///   - placeholder: A place not on the hike yet, whose pin stands in the
    ///     middle of the map whether or not the hike's places are shown.
    ///   - onOpen: What a tap on one of the pins does.
    func trailPlacePins(
        _ controller: TrailPlacePinController?,
        rows: [TrailPlaceRow],
        placeholder: TrailPlaceRow? = nil,
        onOpen: ((UUID) -> Void)? = nil
    ) -> some View {
        modifier(
            TrailPlacePinsModifier(controller: controller, rows: rows, placeholder: placeholder, onOpen: onOpen)
        )
    }
}

/// The claim, as a modifier, because the token has to outlive the body that
/// created it.
private struct TrailPlacePinsModifier: ViewModifier {
    let controller: TrailPlacePinController?
    let rows: [TrailPlaceRow]
    let placeholder: TrailPlaceRow?
    let onOpen: ((UUID) -> Void)?

    @State private var token: Int?
    @Environment(\.sheetDepth) private var depth

    func body(content: Content) -> some View {
        content
            .onAppear {
                // A screen that appears twice without disappearing holds one
                // claim.
                if let token { controller?.detach(token: token) }
                token = controller?.attach(rows, placeholder: placeholder, depth: depth, onOpen: onOpen)
            }
            .onChange(of: rows) { _, updated in
                guard let token else { return }
                controller?.update(updated, token: token, placeholder: placeholder)
            }
            .onChange(of: placeholder) { _, updated in
                guard let token else { return }
                controller?.update(rows, token: token, placeholder: updated)
            }
            .onDisappear {
                guard let token else { return }
                controller?.detach(token: token)
                self.token = nil
            }
    }
}

/// A hike's places on the map, claimed for a whole screen. It hangs off the
/// screen's container and not off the *Places* section, or flipping the hike's
/// *Details* to *History* would take the pins with the list.
///
/// A view of its own that reads the places in its own body, so that a place
/// arriving, or a keystroke in ``HikePlaceAdder``, redraws this and not the
/// screen.
struct HikePlacePinClaim: View {
    let hike: Hike
    let controller: TrailPlacePinController?
    /// The hike's line as its screens read it: see ``ShownLine``. `nil` on a
    /// recording's screen, which has no line until Stop.
    var line: ShownLine?
    var placeholder: TrailPlaceRow?
    var onOpen: ((UUID) -> Void)?

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .trailPlacePins(
                controller,
                rows: hike.orderedPlaces(on: line, preparedBy: controller?.placeRows),
                placeholder: placeholder,
                onOpen: onOpen
            )
    }
}

// MARK: - The map's half

extension MapView.Coordinator {
    func observeHikePlaces(_ controller: TrailPlacePinController, on mapView: MKMapView) {
        hikePlaceController = controller
        // The placeholder is not among the others: it stands still while the
        // map moves under it.
        let placeholderID = controller.placeholderID
        applyPlaceAnnotations(
            controller.rows.filter { $0.id != placeholderID },
            belongsToDraft: false,
            to: \.hikePlaceAnnotations,
            on: mapView
        )
        applyPlacePlacement(controller, on: mapView)
        reobserving(self, mapView, controller) {
            _ = controller.rows
            _ = controller.placeholderID
        } onChange: { coordinator, map, model in
            coordinator.observeHikePlaces(model, on: map)
        }
    }

    /// The maker's own places, called from ``applyTrailDraft(_:on:)`` and not
    /// observed here, because they are drawn only while the maker is up.
    func applyTrailDraftPlaces(_ rows: [TrailPlaceRow], on mapView: MKMapView) {
        applyPlaceAnnotations(
            rows,
            belongsToDraft: true,
            to: \.trailDraftPlaceAnnotations,
            on: mapView
        )
    }

    /// Rebuilds one source's pins wholesale: a few dozen, a few times a
    /// session. The guard compares whole rows, because a place can change its
    /// glyph, its heading and its name without moving.
    private func applyPlaceAnnotations(
        _ rows: [TrailPlaceRow],
        belongsToDraft: Bool,
        to storage: ReferenceWritableKeyPath<MapView.Coordinator, [TrailPlaceAnnotation]>,
        on mapView: MKMapView
    ) {
        let drawn = self[keyPath: storage]
        guard drawn.count != rows.count
            || !zip(drawn, rows).allSatisfy({ annotation, row in
                annotation.matches(row, belongsToDraft: belongsToDraft)
            })
        else { return }

        if !drawn.isEmpty {
            mapView.removeAnnotations(drawn)
            self[keyPath: storage] = []
            // The tidy-up every removal of annotations makes.
            refreshOpenCallout(on: mapView)
        }
        guard !rows.isEmpty else { return }
        let annotations = rows.map { row in
            TrailPlaceAnnotation(row: row, belongsToDraft: belongsToDraft)
        }
        self[keyPath: storage] = annotations
        mapView.addAnnotations(annotations)
    }
}
