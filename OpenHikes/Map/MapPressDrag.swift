//
//  MapPressDrag.swift
//  OpenHikes
//
//  A finger held on something on the map, which then goes where the finger
//  goes: a stop in the maker, a handle in *Edit Route*, or the line itself.
//
//  **Our own recognizer, not `MKAnnotationView.isDraggable`**, which reports
//  only that a drag started and finished. A stop's two legs would stay where
//  they were and jump as the finger lifted, and the *line* is what a hiker is
//  aiming.
//
//  **The map does not scroll while something is held.**
//  `shouldRecognizeSimultaneouslyWith` is not enough: MapKit's own pan has
//  its own delegate, which a "no" from ours does not bind.
//

import MapKit

#if canImport(UIKit)
import UIKit

class MapPressDrag: UILongPressGestureRecognizer {
    enum Step {
        case began(CGPoint)
        case moved(CGPoint)
        case ended(CGPoint)
        /// The finger was taken away by something that is not the hiker, such
        /// as a call.
        case cancelled
    }

    /// Whether there is something to take hold of at a point of the map. A
    /// press anywhere else never begins
    /// (``MapView/Coordinator/gestureRecognizerShouldBegin(_:)``), so a pan
    /// that starts there is still a pan.
    let mayBegin: (CGPoint, MKMapView) -> Bool
    let onStep: (Step, MKMapView) -> Void

    /// Not ``view``, which is `nil` by the time a recognizer taken off its map
    /// hears that its press is cancelled.
    private weak var pressedMap: MKMapView?
    /// Whether this press is why the map is not scrolling, so that a map that
    /// was already still is left still.
    private var stoppedScrolling = false

    init(
        after duration: TimeInterval,
        delegate: any UIGestureRecognizerDelegate,
        mayBegin: @escaping (CGPoint, MKMapView) -> Bool,
        onStep: @escaping (Step, MKMapView) -> Void
    ) {
        self.mayBegin = mayBegin
        self.onStep = onStep
        super.init(target: nil, action: nil)
        minimumPressDuration = duration
        self.delegate = delegate
        addTarget(self, action: #selector(takeState))
    }

    @objc private func takeState() {
        if state == .began { pressedMap = view as? MKMapView }
        guard let map = pressedMap else { return }
        switch state {
        case .began: onStep(.began(location(in: map)), map)
        case .changed: onStep(.moved(location(in: map)), map)
        case .ended: onStep(.ended(location(in: map)), map)
        case .possible: break
        case .cancelled, .failed: onStep(.cancelled, map)
        @unknown default: onStep(.cancelled, map)
        }
    }

    /// Whoever takes hold of something calls this, and ``letScroll(_:)`` once
    /// it is let go, whether the finger has lifted or not.
    func holdStill(_ map: MKMapView) {
        guard map.isScrollEnabled else { return }
        map.isScrollEnabled = false
        stoppedScrolling = true
    }

    func letScroll(_ map: MKMapView) {
        guard stoppedScrolling else { return }
        stoppedScrolling = false
        map.isScrollEnabled = true
    }
}
#endif
