//
//  MapPlacePlacement.swift
//  OpenHikes
//
//  Putting a new place exactly where it is: while ``HikePlaceAdder`` is up its
//  pin is a view fixed at the middle of the map the sheet leaves
//  (``MapView/Coordinator/focusPoint(in:)``), and wherever the map comes to
//  rest under it is where the place goes. Never snapped to the line, by the
//  owner's decision.
//
//  - **The camera is moved once**, in the pass the placeholder first appears
//    in, so that no settle in between is read as the hiker's move.
//  - **From then on every settle is read**, one no finger made included,
//    because a place must never go anywhere but under its pin. Following the
//    hiker is switched off for the same reason: a map that followed each fix
//    would carry the place along.
//  - **When the middle moves, the map moves with the pin.** Rotation moves it,
//    and so does the sheet's middle detent when it is first measured, which is
//    at the next drag. So it is checked on every settle, every redraw of the
//    placeholder and every report from the sheet. A middle found moved only at
//    the next settle would undo that settle's pan.
//

import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// What the map holds of a placement: see
/// ``MapView/Coordinator/placePlacement``.
struct PlacePlacementState {
    /// The placeholder the camera was moved for, so a redraw of the same one,
    /// as when its kind changes, does not move it again.
    var placeholderID: UUID?
    /// Where the pin stood at the last read.
    var focus: CGPoint?

    #if canImport(UIKit)
    weak var pin: PlacePlacementPinView?
    #endif
}

extension MapView.Coordinator {
    /// How far the middle of the map may move between two reads before it
    /// counts as having moved. Less is the sheet's measured rest wobbling.
    private static let placementFocusTolerance: CGFloat = 1

    /// Stands the pin for the controller's placeholder, moving the map to put
    /// its spot under it the first time, or takes it down. Called whenever a
    /// saved hike's places are redrawn.
    func applyPlacePlacement(_ controller: TrailPlacePinController, on mapView: MKMapView) {
        #if canImport(UIKit)
        guard let spot = Self.heldSpot(of: controller) else {
            placePlacement.pin?.removeFromSuperview()
            placePlacement = PlacePlacementState()
            return
        }
        let pin = placePlacement.pin ?? addPlacementPin(to: mapView)
        if let row = controller.rows.first(where: { $0.id == spot.id }) {
            pin.show(row.place)
        }
        guard placePlacement.placeholderID != spot.id else {
            keepPlacementUnderPin(spot, on: mapView)
            return
        }
        let focus = focusPoint(in: mapView)
        pin.stand(at: focus)
        placePlacement.placeholderID = spot.id
        placePlacement.focus = focus
        if mapView.userTrackingMode != .none {
            mapView.setUserTrackingMode(.none, animated: false)
        }
        bringUnderPin(spot.coordinate, on: mapView, animated: true)
        #endif
    }

    /// Reads where the map came to rest under the pin.
    func placePlacementRegionDidSettle(on mapView: MKMapView) {
        #if canImport(UIKit)
        guard let pin = placePlacement.pin, let controller = hikePlaceController,
              let spot = Self.heldSpot(of: controller), spot.id == placePlacement.placeholderID
        else { return }
        pin.lower()
        guard !keepPlacementUnderPin(spot, on: mapView) else { return }
        controller.movePlaceholder(to: mapView.convert(focusPoint(in: mapView), toCoordinateFrom: mapView))
        #endif
    }

    /// Keeps the place under the pin when the sheet's measured rest moves the
    /// middle of the map.
    func placePlacementSheetDidMove(on mapView: MKMapView) {
        #if canImport(UIKit)
        guard placePlacement.placeholderID != nil, let controller = hikePlaceController,
              let spot = Self.heldSpot(of: controller), spot.id == placePlacement.placeholderID
        else { return }
        keepPlacementUnderPin(spot, on: mapView)
        #endif
    }

    /// Stands the pin on the middle of the map and moves the map to keep `spot`
    /// under it, answering whether the middle had moved.
    @discardableResult private func keepPlacementUnderPin(_ spot: HikePlaceSpot, on mapView: MKMapView) -> Bool {
        let focus = focusPoint(in: mapView)
        guard let held = placePlacement.focus,
              hypot(held.x - focus.x, held.y - focus.y) > Self.placementFocusTolerance
        else { return false }
        placePlacement.focus = focus
        #if canImport(UIKit)
        placePlacement.pin?.stand(at: focus)
        #endif
        bringUnderPin(spot.coordinate, on: mapView, animated: false)
        return true
    }

    /// Lifts the pin off the map while the map moves under it.
    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        #if canImport(UIKit)
        placePlacement.pin?.lift()
        notePlacesAroundMove(of: mapView)
        #endif
    }

    /// Where the map last left the placeholder, or where the form opened it.
    private static func heldSpot(of controller: TrailPlacePinController) -> HikePlaceSpot? {
        guard let id = controller.placeholderID,
              let row = controller.rows.first(where: { $0.id == id })
        else { return nil }
        return controller.placement(of: HikePlaceSpot(row.place.clCoordinate, id: id))
    }

    /// Moves the map so `coordinate` is under the pin: at a photograph's span
    /// when the map shows more than that, and otherwise at the zoom the hiker
    /// chose.
    private func bringUnderPin(_ coordinate: CLLocationCoordinate2D, on mapView: MKMapView, animated: Bool) {
        let span = MapController.photoSpotSpanMeters
        let shownMeters = mapView.visibleMapRect.width / MKMapPointsPerMeterAtLatitude(coordinate.latitude)
        guard shownMeters <= span else {
            show(
                MKCoordinateRegion(center: coordinate, latitudinalMeters: span, longitudinalMeters: span),
                on: mapView,
                animated: animated
            )
            return
        }
        // Measured on the map as it is drawn and not in map points, so a map
        // the hiker has turned slides the right way.
        let point = mapView.convert(coordinate, toPointTo: mapView)
        let focus = focusPoint(in: mapView)
        let center = CGPoint(
            x: mapView.bounds.midX + point.x - focus.x,
            y: mapView.bounds.midY + point.y - focus.y
        )
        mapView.setCenter(mapView.convert(center, toCoordinateFrom: mapView), animated: animated)
    }

    #if canImport(UIKit)
    private func addPlacementPin(to mapView: MKMapView) -> PlacePlacementPinView {
        let pin = PlacePlacementPinView()
        mapView.addSubview(pin)
        placePlacement.pin = pin
        return pin
    }
    #endif
}

#if canImport(UIKit)
/// The pin a new place is put down with: its kind's glyph held up on a stem
/// over a dot, which is the exact spot. Not an annotation view, because it
/// stays at a point on the screen while the coordinates move under it.
final class PlacePlacementPinView: UIView {
    private static let badgeSize: CGFloat = 36
    private static let glyphSize: CGFloat = 16
    private static let borderWidth: CGFloat = 2
    private static let stemWidth: CGFloat = 3
    private static let stemLength: CGFloat = 14
    private static let dotSize: CGFloat = 8
    private static let liftHeight: CGFloat = 10
    private static let liftDuration: TimeInterval = 0.15
    private static let shadowOpacity: Float = 0.3
    private static let shadowRadius: CGFloat = 3
    private static let shadowOffset = CGSize(width: 0, height: 2)

    private let badge = UIView()
    private let glyph = UIImageView()
    private let stem = UIView()
    private let dot = UIView()
    /// What the badge was last drawn as, so a redraw of the same place sets
    /// nothing.
    private var shownSymbol: TrailPlaceSymbol??

    init() {
        let height = Self.badgeSize + Self.stemLength + Self.dotSize
        super.init(frame: CGRect(x: 0, y: 0, width: Self.badgeSize, height: height))
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "hike-place-placeholder"
        accessibilityLabel = String(localized: "New place")
        accessibilityTraits = .image

        dot.frame = CGRect(
            x: (Self.badgeSize - Self.dotSize) / 2,
            y: height - Self.dotSize,
            width: Self.dotSize,
            height: Self.dotSize
        )
        dot.layer.cornerRadius = Self.dotSize / 2
        dot.backgroundColor = .black.withAlphaComponent(CGFloat(Self.shadowOpacity))
        dot.layer.borderColor = UIColor.white.cgColor
        dot.layer.borderWidth = 1

        // From the badge's middle down to the dot's, so the badge can rise off
        // it without leaving a gap.
        stem.frame = CGRect(
            x: (Self.badgeSize - Self.stemWidth) / 2,
            y: Self.badgeSize / 2,
            width: Self.stemWidth,
            height: height - Self.dotSize / 2 - Self.badgeSize / 2
        )
        stem.layer.cornerRadius = Self.stemWidth / 2

        badge.frame = CGRect(x: 0, y: 0, width: Self.badgeSize, height: Self.badgeSize)
        badge.layer.cornerRadius = Self.badgeSize / 2
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = Self.borderWidth
        badge.layer.shadowColor = UIColor.black.cgColor
        badge.layer.shadowOpacity = Self.shadowOpacity
        badge.layer.shadowRadius = Self.shadowRadius
        badge.layer.shadowOffset = Self.shadowOffset

        glyph.frame = badge.bounds.insetBy(
            dx: (Self.badgeSize - Self.glyphSize) / 2,
            dy: (Self.badgeSize - Self.glyphSize) / 2
        )
        glyph.contentMode = .scaleAspectFit
        glyph.tintColor = .white
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: Self.glyphSize, weight: .semibold)
        badge.addSubview(glyph)

        addSubview(dot)
        addSubview(stem)
        addSubview(badge)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PlacePlacementPinView is created in code only")
    }

    func show(_ place: TrailPlace) {
        guard shownSymbol != .some(place.symbol) else { return }
        shownSymbol = .some(place.symbol)
        let tint = UIColor(place.tint)
        badge.backgroundColor = tint
        stem.backgroundColor = tint
        glyph.image = UIImage(systemName: place.systemImageName)
    }

    /// Puts the dot on `point`, in the map's own points.
    func stand(at point: CGPoint) {
        center = CGPoint(x: point.x, y: point.y - bounds.height / 2 + Self.dotSize / 2)
    }

    func lift() {
        setLifted(true)
    }

    func lower() {
        setLifted(false)
    }

    private func setLifted(_ lifted: Bool) {
        let transform = lifted ? CGAffineTransform(translationX: 0, y: -Self.liftHeight) : .identity
        guard badge.transform != transform else { return }
        UIView.animate(withDuration: Self.liftDuration, delay: 0, options: [.beginFromCurrentState]) {
            self.badge.transform = transform
        }
    }
}
#endif
