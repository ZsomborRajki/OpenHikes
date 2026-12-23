//
//  MapCoordinatorTests+ControlTouches.swift
//  OpenHikesTests
//
//  A finger on a control over the map does nothing to the map under it: a tap
//  chooses no country, and a press takes hold of no stop, handle or line.
//
//  Asked of the delegate and the tap's handler, with recognizers whose finger
//  the suite places, because the calls they lead to never ask what is on top.
//

#if os(iOS)
import CoreLocation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing
import UIKit

/// A tap that has just lifted from ``point``.
private final class PlacedTap: UITapGestureRecognizer {
    var point = CGPoint.zero

    override var state: UIGestureRecognizer.State {
        get { .ended }
        set { /* lifted, whatever the touch system says */ }
    }

    override func location(in _: UIView?) -> CGPoint { point }
}

/// A press whose finger is at ``point``.
private final class PlacedPress: UILongPressGestureRecognizer {
    var point = CGPoint.zero

    override func location(in _: UIView?) -> CGPoint { point }
}

extension MapCoordinatorTests {
    private enum Ground {
        static let ljubljana = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        private static let latitude: Double = 46.05
        private static let longitude: Double = 14.5
        /// Well inside Slovenia's outline, so that all of the map is over it.
        static let withinSlovenia: Double = 0.1
        /// The whole of the ridge route, with its middle further than a
        /// fingertip from its end.
        static let alongTheRidge: Double = 0.02
    }

    private func show(_ span: Double, around center: CLLocationCoordinate2D, on map: MKMapView) {
        map.setRegion(
            MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)
            ),
            animated: false
        )
    }

    // MARK: Taps while Offline Maps is up

    @Test("a tap on a control or a pin over a listed country does not choose the country")
    func aTapOnAControlChoosesNoCountry() throws {
        let outlines = OfflineCountryOutlines()
        var view = mapView()
        view.countryOutlines = outlines
        let coordinator = MapView.Coordinator()
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        show(Ground.withinSlovenia, around: Ground.ljubljana, on: map)
        var chosen: [String] = []
        let token = outlines.attach { chosen.append($0) }
        let slovenia = OfflineCountryFixture.country(bytes: Data("SI".utf8))
        outlines.show([slovenia], installed: [], selected: nil, token: token)
        let pin = MKAnnotationView(annotation: MKPointAnnotation(), reuseIdentifier: nil)
        pin.frame = CGRect(x: 100, y: 150, width: 40, height: 40)
        map.addSubview(pin)
        let dot = MKUserLocationView(annotation: map.userLocation, reuseIdentifier: nil)
        dot.frame = CGRect(x: 250, y: 150, width: 20, height: 20)
        map.addSubview(dot)

        for covering in [try #require(coordinator.trackingButton), try #require(coordinator.attributionView), pin] {
            let spot = CGPoint(x: covering.frame.midX, y: covering.frame.midY)
            try #require(coordinator.isTapClaimed(at: spot, in: map), "precondition: something is over the map there")
            tap(at: spot, on: map, coordinator)
            #expect(chosen.isEmpty, "the tap belongs to \(type(of: covering))")
        }

        tap(at: CGPoint(x: 180, y: 250), on: map, coordinator)
        #expect(chosen == ["SI"], "beside them it is the country's")

        let onTheDot = CGPoint(x: dot.frame.midX, y: dot.frame.midY)
        try #require(coordinator.isTapClaimed(at: onTheDot, in: map), "precondition: the dot is under the finger")
        tap(at: onTheDot, on: map, coordinator)
        #expect(chosen == ["SI", "SI"], "the hiker's own dot answers no tap")
    }

    /// Taps the map at `point` through the recognizer's own handler.
    private func tap(at point: CGPoint, on map: MKMapView, _ coordinator: MapView.Coordinator) {
        let recognizer = PlacedTap()
        recognizer.point = point
        map.addGestureRecognizer(recognizer)
        defer { map.removeGestureRecognizer(recognizer) }
        coordinator.handleRouteTap(recognizer)
    }

    // MARK: Presses

    /// Asks the delegate about `press` at `point`, with an annotation's view
    /// there and with the location button's pill over that. The suite's map is in
    /// no window, so MapKit makes no view of its own for a stop or a handle.
    private func expectThePillKeeps(
        _ press: PlacedPress,
        at point: CGPoint,
        on map: MKMapView,
        _ coordinator: MapView.Coordinator,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let pill = try #require(coordinator.trackingButton, sourceLocation: sourceLocation)
        let side = MapGlassPill.controlSize
        let held = MKAnnotationView(annotation: MKPointAnnotation(), reuseIdentifier: nil)
        held.frame = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        map.insertSubview(held, belowSubview: pill)
        press.point = point
        map.addGestureRecognizer(press)
        defer {
            held.removeFromSuperview()
            map.removeGestureRecognizer(press)
        }
        try #require(coordinator.isTapClaimed(at: point, in: map), sourceLocation: sourceLocation)
        #expect(
            coordinator.gestureRecognizerShouldBegin(press),
            "on an annotation alone, it is the press's",
            sourceLocation: sourceLocation
        )

        // As a map panned under it would.
        pill.isUserInteractionEnabled = true
        pill.translatesAutoresizingMaskIntoConstraints = true
        pill.frame = held.frame
        #expect(coordinator.isOnControl(at: point, in: map), sourceLocation: sourceLocation)
        #expect(
            !coordinator.gestureRecognizerShouldBegin(press),
            "under a button, it is the button's",
            sourceLocation: sourceLocation
        )

        // As a control fading out is.
        pill.isUserInteractionEnabled = false
        #expect(
            coordinator.gestureRecognizerShouldBegin(press),
            "a button that has gone leaves it to the press",
            sourceLocation: sourceLocation
        )
    }

    @Test("a press on a button takes hold of no stop under it")
    func aPressOnAButtonTakesHoldOfNoStop() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        show(Ground.withinSlovenia, around: Ground.ljubljana, on: map)
        trailMaker.setEditing(true)
        trailMaker.appendWaypoint(at: Ground.ljubljana)
        await settle(until: "the stop to reach the map") { coordinator.trailDraftCoordinates.count == 1 }
        let press = PlacedPress()
        coordinator.trailDraftDragRecognizer = press

        try expectThePillKeeps(press, at: map.convert(Ground.ljubljana, toPointTo: map), on: map, coordinator)
    }

    @Test("a press on a button takes hold of no trim handle under it, and pulls no line")
    func aPressOnAButtonMovesNothingOfEditRoute() async throws {
        let route = Fixture.ridgeRoute
        let coordinator = MapView.Coordinator()
        let view = mapView(route: Self.route(coordinates: route))
        let map = makeMap(view, coordinator)
        defer { detach(map) }
        view.update(map, coordinator)
        let session = RouteTrimSession()
        await session.load(route)
        session.show(on: routeTrim)
        await settle(until: "the trim's handles to be on the map") { coordinator.routeTrimMap.endHandle != nil }
        let end = try #require(coordinator.routeTrimMap.endHandle).coordinate
        let line = try #require(session.line)
        let middle = try #require(line.profile.coordinate(atDistance: line.totalMeters / 2))
        show(Ground.alongTheRidge, around: middle, on: map)

        let drag = PlacedPress()
        coordinator.routeTrimMap.dragRecognizer = drag
        try expectThePillKeeps(drag, at: map.convert(end, toPointTo: map), on: map, coordinator)

        let pull = PlacedPress()
        coordinator.routeTrimMap.stretch.pullRecognizer = pull
        try expectThePillKeeps(pull, at: map.convert(middle, toPointTo: map), on: map, coordinator)
    }
}
#endif
