//
//  MapTrailDraftDrag.swift
//  OpenHikes
//
//  Moving a point that is already down, with a finger on its pin: the press is
//  ``MapPressDrag``'s.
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

    /// Once a map: a second would answer the gesture with two drags.
    func installTrailDraftDrag(on mapView: MKMapView) {
        let press = MapPressDrag(after: Self.waypointGrabPressDuration, delegate: self) { [weak self] point, map in
            self?.trailDraftWaypointIndex(at: point, in: map) != nil
        } onStep: { [weak self] step, map in
            switch step {
            case .began(let point): self?.beginTrailDraftDrag(at: point, in: map)
            case .moved(let point): self?.moveTrailDraftDrag(to: point, in: map)
            case .ended: self?.endTrailDraftDrag(on: map)
            // The hiker did not let go, so the point goes back.
            case .cancelled: self?.cancelTrailDraftDrag(on: map)
            }
        }
        press.allowableMovement = Self.waypointGrabAllowableMovement
        trailDraftDragRecognizer = press
        mapView.addGestureRecognizer(press)
    }

    /// Answers whether there was a point under `point`. Apart from the
    /// recognizer, so that a suite can call it.
    @discardableResult func beginTrailDraftDrag(at point: CGPoint, in mapView: MKMapView) -> Bool {
        guard let controller = trailDraftController,
              let index = trailDraftWaypointIndex(at: point, in: mapView),
              controller.beginDrag(ofWaypointAt: index) else { return false }
        let pin = mapView.convert(trailDraftCoordinates[index], toPointTo: mapView)
        trailDraftDragOffset = CGSize(width: pin.x - point.x, height: pin.y - point.y)
        trailDraftDragRecognizer?.holdStill(mapView)
        // What a drawn line answers a tap with.
        HapticMoment.targetHit.play()
        return true
    }

    /// Keeps the offset the press began with.
    func moveTrailDraftDrag(to point: CGPoint, in mapView: MKMapView) {
        guard let controller = trailDraftController,
              controller.draft.drag != nil else { return }
        let moved = CGPoint(
            x: point.x + trailDraftDragOffset.width,
            y: point.y + trailDraftDragOffset.height
        )
        controller.dragWaypoint(to: mapView.convert(moved, toCoordinateFrom: mapView))
    }

    /// The drawing changes here and nowhere earlier in the gesture.
    func endTrailDraftDrag(on mapView: MKMapView) {
        let moved = trailDraftController?.endDrag() == true
        trailDraftDragRecognizer?.letScroll(mapView)
        // A press that went nowhere is not an edit.
        if moved { HapticMoment.rowMoved.play() }
    }

    func cancelTrailDraftDrag(on mapView: MKMapView) {
        trailDraftController?.cancelDrag()
        trailDraftDragRecognizer?.letScroll(mapView)
    }

    /// Measured against the pins the map is drawing and not the draft, because
    /// they are what the hiker aimed at.
    func trailDraftWaypointIndex(at point: CGPoint, in mapView: MKMapView) -> Int? {
        guard trailDraftController?.isEditing == true else { return nil }
        return nearestIndex(to: point, among: trailDraftCoordinates, in: mapView)
    }
}
#endif
