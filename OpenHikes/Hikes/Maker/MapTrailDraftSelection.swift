//
//  MapTrailDraftSelection.swift
//  OpenHikes
//
//  What a touch on the maker's map opens, as in Apple Maps: **a press and
//  hold drops a pin** and opens its card, and a *tap* opens the card of
//  whatever it lands on, chooses a grey route, or on open ground closes the
//  card that is up.
//
//  The map raises ``TrailDraftController/selection``, and the maker's screen
//  presents it (``TrailPlaceSheet``).
//
//  The maker's annotations show no callout, because MapKit closes one it did
//  not open itself 150–500 ms after this app's tap. They are deselected the
//  moment they are selected: one left selected would swallow the next tap on
//  the same pin.
//

import MapKit
import OpenHikesData
import OpenHikesShared
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The pin a press and hold drops. There is at most one
/// (``TrailDraftController/droppedPin``).
final class TrailDraftDroppedPin: NSObject, MKAnnotation {
    static let reuseIdentifier = "trailDraftDroppedPin"

    @objc dynamic let coordinate: CLLocationCoordinate2D

    /// What the place under the pin is called, for a pin dropped on one of the
    /// map's own labels, or empty for open map.
    let placeName: String

    /// `@objc`, because MapKit reads both keys by key-value coding once a
    /// second annotation is up (`MapAnnotationKeyCodingTests`).
    @objc let title: String?
    @objc let subtitle: String? = nil

    init(coordinate: CLLocationCoordinate2D, placeName: String = "") {
        self.coordinate = coordinate
        self.placeName = placeName
        title = placeName.isEmpty ? String(localized: "Dropped Pin") : placeName
    }
}

extension MapView.Coordinator {
    /// A tap on the maker's canvas: a grey route is chosen, and anything else
    /// closes the card that is up. Answers whether the maker took the tap. One
    /// that landed on a view is left alone: an annotation's reaches
    /// ``selectTrailDraftAnnotation(_:on:)`` through MapKit's selection.
    @discardableResult func handleTrailDraftTap(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let controller = trailDraftController, controller.isEditing else { return false }
        guard !isTapClaimed(at: point, in: mapView) else { return false }
        if let alternative = trailDraftAlternative(at: point, in: mapView) {
            takeTrailDraftRoute(alternative, of: controller)
            HapticMoment.targetHit.play()
        } else if isNamedTrailDraftPin(near: point, in: mapView) {
            // The label under this touch was selected first and opened its card
            // (`MapTrailDraftFeatures.swift`). Closing it would answer one tap
            // twice.
        } else {
            controller.select(nil)
        }
        return true
    }

    /// A press and hold on the maker's canvas: drops the pin there and opens
    /// its card. Answers whether it did. Apart from the recognizer, which a
    /// suite cannot drive. The leg is asked for on screen, while the press is
    /// still where the thumb is.
    @discardableResult func dropTrailDraftPin(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let controller = trailDraftController, controller.isEditing else { return false }
        let leg = trailDraftLegIndex(at: point, in: mapView).flatMap { index in
            trailDraftLegs.indices.contains(index) ? trailDraftLegs[index].ends : nil
        }
        controller.dropPin(TrailDraftDroppedPinSpot(
            coordinate: mapView.convert(point, toCoordinateFrom: mapView),
            leg: leg
        ))
        HapticMoment.pinDropped.play()
        return true
    }

    /// A tap on one of the maker's own annotations, or on one of the map's own
    /// labels while drawing. Answers whether it was one.
    func selectTrailDraftAnnotation(_ view: MKAnnotationView, on mapView: MKMapView) -> Bool {
        // A label becomes the maker's dropped pin.
        if selectTrailDraftFeature(view.annotation, on: mapView) { return true }
        guard let controller = trailDraftController, controller.isEditing,
              let annotation = view.annotation else { return false }
        switch annotation {
        case let stop as TrailDraftWaypointAnnotation:
            controller.select(.stop(stop.waypointID))
        case let place as TrailPlaceAnnotation where place.belongsToDraft:
            controller.select(.place(place.place.id))
        case let photo as TrailDraftPhotoAnnotation:
            controller.select(.photo(photo.photo.fileURL))
        case let time as TrailDraftTravelTimeAnnotation:
            guard let choice = time.choice else { break }
            takeTrailDraftRoute(choice, of: controller)
        case is TrailDraftRoutingAnnotation:
            // It says something and does nothing. Taken, because a bubble left
            // selected would not hear a second tap, but with no haptic, which
            // would say the tap *did* something.
            mapView.deselectAnnotation(annotation, animated: false)
            return true
        case is TrailDraftDroppedPin:
            // Its card again: closing it left the pin standing.
            controller.select(.droppedPin)
        default:
            return false
        }
        mapView.deselectAnnotation(annotation, animated: false)
        HapticMoment.targetHit.play()
        return true
    }

    /// Draws the gray route the hiker tapped, on its line or on its time, and
    /// retires the tip that asks for that tap.
    private func takeTrailDraftRoute(_ choice: TrailDraftRouteChoice, of controller: TrailDraftController) {
        guard controller.chooseRoute(choice.alternativeIndex, forLegAt: choice.legIndex) else { return }
        controlUsed(retiring: MakerRouteChoiceTip())
    }

    /// Puts the dropped pin where the controller says, or takes it away.
    func applyTrailDraftDroppedPin(_ spot: TrailDraftDroppedPinSpot?, on mapView: MKMapView) {
        if let pin = trailDraftDroppedPin, let spot,
           pin.coordinate.latitude == spot.latitude, pin.coordinate.longitude == spot.longitude,
           pin.placeName == spot.name {
            return
        }
        if let pin = trailDraftDroppedPin {
            trailDraftDroppedPin = nil
            mapView.removeAnnotation(pin)
        }
        guard let spot else { return }
        let pin = TrailDraftDroppedPin(coordinate: spot.clCoordinate, placeName: spot.name)
        trailDraftDroppedPin = pin
        mapView.addAnnotation(pin)
    }

    /// The view for any of the maker's kinds, or `nil` for anything else.
    func makerAnnotationView(
        for annotation: any MKAnnotation,
        on mapView: MKMapView
    ) -> MKAnnotationView? {
        switch annotation {
        case let waypoint as TrailDraftWaypointAnnotation:
            trailDraftAnnotationView(for: waypoint, on: mapView)
        case let place as TrailPlaceAnnotation:
            trailPlaceAnnotationView(for: place, on: mapView)
        case let time as TrailDraftTravelTimeAnnotation:
            trailDraftTravelTimeView(for: time, on: mapView)
        case let routing as TrailDraftRoutingAnnotation:
            trailDraftRoutingView(for: routing, on: mapView)
        case let dropped as TrailDraftDroppedPin:
            trailDraftDroppedPinView(for: dropped, on: mapView)
        case let photo as TrailDraftPhotoAnnotation:
            trailDraftPhotoView(for: photo, on: mapView)
        default:
            nil
        }
    }

    private func trailDraftDroppedPinView(
        for annotation: TrailDraftDroppedPin,
        on mapView: MKMapView
    ) -> MKAnnotationView {
        let view = mapView.reusableView(
            MKMarkerAnnotationView.self,
            for: annotation,
            reuseIdentifier: TrailDraftDroppedPin.reuseIdentifier
        )
        view.canShowCallout = false
        view.animatesWhenAdded = true
        #if os(iOS)
        view.markerTintColor = .systemRed
        #endif
        // MapKit must not declutter away a pin the hiker has just put there.
        view.displayPriority = .required
        view.accessibilityIdentifier = "trail-draft-dropped-pin"
        return view
    }
}

#if canImport(UIKit)
/// The press that drops a pin. Its own class, so that the map's delegate can
/// tell it from the press that drags a stop.
final class TrailDraftPinDropRecognizer: UILongPressGestureRecognizer {}

extension MapView.Coordinator {
    /// How long a finger has to rest on open map before it drops a pin: the
    /// system's own long press. It never competes with
    /// ``waypointGrabPressDuration``, which begins only over a pin, where this
    /// one does not.
    static let pinDropPressDuration: TimeInterval = 0.5

    /// Adds the press that drops a pin. Idempotent: a second one would drop two
    /// pins for one press.
    func installTrailDraftPinDrop(on mapView: MKMapView) {
        let installed = mapView.gestureRecognizers ?? []
        guard !installed.contains(where: { $0 is TrailDraftPinDropRecognizer }) else { return }
        let recognizer = TrailDraftPinDropRecognizer(
            target: self,
            action: #selector(handleTrailDraftPinDrop(_:))
        )
        recognizer.minimumPressDuration = Self.pinDropPressDuration
        // The delegate that decides where each press may begin.
        recognizer.delegate = self
        mapView.addGestureRecognizer(recognizer)
    }

    @objc func handleTrailDraftPinDrop(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let mapView = recognizer.view as? MKMapView else { return }
        let point = recognizer.location(in: mapView)
        // Outside the maker the same press is *Places Around Trail*'s
        // (``TrailPlacesAround``).
        guard trailDraftController?.isEditing == true else {
            if placesAroundMap.around?.dropPin(at: mapView.convert(point, toCoordinateFrom: mapView)) == true {
                HapticMoment.pinDropped.play()
            }
            return
        }
        dropTrailDraftPin(at: point, in: mapView)
    }

    /// Whether a press at `point` may drop a pin: only while drawing or while
    /// *Places Around Trail* is up, never on one of the maker's stops, which
    /// that press moves, and never on a view that has its own claim.
    func mayDropTrailDraftPin(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard trailDraftController?.isEditing == true || placesAroundMap.around?.isActive == true else { return false }
        return trailDraftWaypointIndex(at: point, in: mapView) == nil
            && !isTapClaimed(at: point, in: mapView)
    }
}
#endif
