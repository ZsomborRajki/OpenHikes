//
//  MapTrailDraftDrag.swift
//  OpenHikes
//
//  Moving a point that is already down, with a finger on its pin.
//
//  **Our own recognizer, not `MKAnnotationView.isDraggable`**, which reports
//  only that a drag started and finished. The two legs would stay where they
//  were and jump as the finger lifted, and the *line* is what a hiker is
//  aiming.
//
//  **The map's scrolling is off while a pin is held.**
//  `shouldRecognizeSimultaneouslyWith` is not enough: MapKit's own pan has
//  its own delegate, which a "no" from ours does not bind. A press anywhere
//  but on a pin never begins
//  (``MapView/Coordinator/gestureRecognizerShouldBegin(_:)``), so panning is
//  otherwise untouched.
//
//  The distance from the touch to the pin is taken once and carried, so that
//  the pin does not jump to the thumb.
//

import CoreLocation
import MapKit
import OpenHikesShared

#if canImport(UIKit)
import UIKit

extension MapView.Coordinator {
    /// How long a finger has to be still on a pin before it takes hold of it.
    /// Shorter than the system's half-second, because the hiker has already
    /// decided to move it. Long enough that a pan which begins over a pin is
    /// still a pan: it moves further than ``waypointGrabAllowableMovement``
    /// well inside it.
    static let waypointGrabPressDuration: TimeInterval = 0.25

    /// How far the finger may drift before the press is abandoned as a pan.
    static let waypointGrabAllowableMovement: CGFloat = 10

    /// Adds the recognizer that moves a waypoint. Idempotent: a second one
    /// would answer the gesture with two drags.
    func installTrailDraftDrag(on mapView: MKMapView) {
        guard trailDraftDragRecognizer == nil else { return }
        let recognizer = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleTrailDraftDrag(_:))
        )
        recognizer.minimumPressDuration = Self.waypointGrabPressDuration
        recognizer.allowableMovement = Self.waypointGrabAllowableMovement
        // The delegate the route tap uses, where `gestureRecognizerShouldBegin`
        // tells the two apart.
        recognizer.delegate = self
        trailDraftDragRecognizer = recognizer
        mapView.addGestureRecognizer(recognizer)
    }

    @objc func handleTrailDraftDrag(_ recognizer: UILongPressGestureRecognizer) {
        guard let mapView = recognizer.view as? MKMapView else { return }
        let point = recognizer.location(in: mapView)
        switch recognizer.state {
        case .began:
            beginTrailDraftDrag(at: point, in: mapView)
        case .changed:
            moveTrailDraftDrag(to: point, in: mapView)
        case .ended:
            endTrailDraftDrag(on: mapView)
        // The finger was taken away by something that is not the hiker, such as
        // a call, so the point goes back.
        case .cancelled, .failed:
            cancelTrailDraftDrag(on: mapView)
        case .possible: break
        @unknown default:
            cancelTrailDraftDrag(on: mapView)
        }
    }

    /// Takes hold of whichever point is under `point`, and answers whether one
    /// was. Apart from the handler, because a suite cannot drive a recognizer.
    @discardableResult func beginTrailDraftDrag(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let controller = trailDraftController,
              let index = trailDraftWaypointIndex(at: point, in: mapView),
              controller.beginDrag(ofWaypointAt: index) else { return false }
        let pin = mapView.convert(trailDraftCoordinates[index], toPointTo: mapView)
        trailDraftDragOffset = CGSize(width: pin.x - point.x, height: pin.y - point.y)
        // Remembered, so that a map that was already not scrolling is handed
        // back as it was found.
        trailDraftDragPausedScrolling = mapView.isScrollEnabled
        mapView.isScrollEnabled = false
        // What a drawn line answers a tap with.
        HapticMoment.targetHit.play()
        return true
    }

    /// Moves the held point to where the finger is now, keeping the offset the
    /// press began with.
    func moveTrailDraftDrag(to point: CGPoint, in mapView: MKMapView) {
        guard let controller = trailDraftController,
              controller.draft.drag != nil else { return }
        let moved = CGPoint(
            x: point.x + trailDraftDragOffset.width,
            y: point.y + trailDraftDragOffset.height
        )
        controller.dragWaypoint(to: mapView.convert(moved, toCoordinateFrom: mapView))
    }

    /// Lets go. The drawing changes here and nowhere earlier in the gesture.
    func endTrailDraftDrag(on mapView: MKMapView) {
        let moved = trailDraftController?.endDrag() == true
        releaseTrailDraftDrag(on: mapView)
        // A press that went nowhere is not an edit.
        if moved { HapticMoment.rowMoved.play() }
    }

    func cancelTrailDraftDrag(on mapView: MKMapView) {
        trailDraftController?.cancelDrag()
        releaseTrailDraftDrag(on: mapView)
    }

    /// Which waypoint is under `point`, if any: the nearest within
    /// ``lineTapTolerancePoints``. Measured against the pins the map is drawing
    /// and not the draft, because they are what the hiker aimed at.
    func trailDraftWaypointIndex(at point: CGPoint, in mapView: MKMapView) -> Int? {
        guard trailDraftController?.isEditing == true,
              !trailDraftCoordinates.isEmpty else { return nil }
        let tolerance = Self.lineTapTolerancePoints
        var best: Int?
        var bestDistance = tolerance
        for (index, coordinate) in trailDraftCoordinates.enumerated() {
            let pin = mapView.convert(coordinate, toPointTo: mapView)
            let distance = hypot(point.x - pin.x, point.y - pin.y)
            guard distance <= bestDistance, best == nil || distance < bestDistance else { continue }
            best = index
            bestDistance = distance
        }
        return best
    }

    /// Hands the map back its own gestures, whichever way the drag ended.
    func releaseTrailDraftDrag(on mapView: MKMapView) {
        guard trailDraftDragPausedScrolling else { return }
        trailDraftDragPausedScrolling = false
        mapView.isScrollEnabled = true
    }
}
#endif
