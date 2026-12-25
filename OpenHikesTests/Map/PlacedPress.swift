//
//  PlacedPress.swift
//  OpenHikesTests
//
//  One of the map's own presses, with a finger the suite places. UIKit sends
//  each step a hop after the state is set, so wait for what one does before
//  the next.
//

#if os(iOS)
import MapKit
@testable import OpenHikes
// What lets a suite set the state the touch system would.
import UIKit.UIGestureRecognizerSubclass

final class PlacedPress: MapPressDrag {
    var point = CGPoint.zero

    /// Takes hold of what `press` does.
    init(inPlaceOf press: MapPressDrag, of coordinator: MapView.Coordinator) {
        super.init(
            after: press.minimumPressDuration,
            delegate: coordinator,
            mayBegin: press.mayBegin,
            onStep: press.onStep
        )
    }

    override func location(in _: UIView?) -> CGPoint { point }

    func hold(at spot: CGPoint) {
        point = spot
        state = .began
    }

    func drag(to spot: CGPoint) {
        point = spot
        state = .changed
    }

    func lift(at spot: CGPoint) {
        point = spot
        state = .ended
    }

    func takeAway() { state = .cancelled }
}
#endif
