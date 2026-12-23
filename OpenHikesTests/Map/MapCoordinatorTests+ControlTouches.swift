//
//  MapCoordinatorTests+ControlTouches.swift
//  OpenHikesTests
//
//  A finger on a control over the map does nothing to the map under it: a tap
//  chooses no country, and a press takes hold of no stop, handle or line.
//
//  Asked of the delegate and the tap's handler in the order UIKit does, with a
//  finger the suite places.
//

#if os(iOS)
import CoreLocation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing
import UIKit

/// A finger that came down on a view.
private final class PlacedTouch: UITouch {
    private let placed: UIView?

    init(on view: UIView?) {
        placed = view
        super.init()
    }

    override var view: UIView? { placed }
}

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
        let coordinator = MapView.Coordinator()
        let (map, chosen) = makeMapOverSlovenia(coordinator)
        defer { detach(map) }
        let credit = try #require(coordinator.attributionView)
        // Apple's own map gives it nothing to say.
        credit.update(with: Self.osm.attribution)
        map.layoutIfNeeded()
        let pin = cover(CGRect(x: 100, y: 150, width: 40, height: 40), of: map, for: MKPointAnnotation())

        for covering in [try #require(coordinator.trackingButton), credit, pin] {
            let spot = CGPoint(x: covering.frame.midX, y: covering.frame.midY)
            try #require(coordinator.isTapClaimed(at: spot, in: map), "precondition: something is over the map there")
            tap(at: spot, on: map, coordinator)
            #expect(chosen.codes.isEmpty, "the tap belongs to \(type(of: covering))")
        }

        tap(at: CGPoint(x: 180, y: 250), on: map, coordinator)
        #expect(chosen.codes == ["SI"], "beside them it is the country's")
    }

    @Test("a tap on a dot that answers none chooses the country under it")
    func aTapOnADotChoosesTheCountry() throws {
        let coordinator = MapView.Coordinator()
        let (map, chosen) = makeMapOverSlovenia(coordinator)
        defer { detach(map) }
        coordinator.applyHighlight(Ground.ljubljana, on: map)
        let preview = (listing: CommunityListing.stub(id: "ridge"), coordinate: Ground.ljubljana)
        coordinator.applyCommunityPreviewHighlight(preview, on: map)
        let dots: [any MKAnnotation] = [
            map.userLocation,
            try #require(coordinator.highlightAnnotation),
            try #require(coordinator.communityPreviewHighlight),
        ]

        for (count, dot) in zip(1..., dots) {
            let frame = CGRect(x: 100, y: 150, width: 40, height: 40)
            let view = cover(frame, of: map, for: dot)
            defer { view.removeFromSuperview() }
            let spot = CGPoint(x: frame.midX, y: frame.midY)
            try #require(coordinator.isTapClaimed(at: spot, in: map), "precondition: the dot is under the finger")
            tap(at: spot, on: map, coordinator)
            #expect(chosen.codes.count == count, "\(type(of: dot))")
        }
    }

    /// The countries a map's taps chose.
    private final class ChosenCountries {
        var codes: [String] = []
    }

    /// A map with nothing but Slovenia under it, and *Offline Maps* up.
    private func makeMapOverSlovenia(
        _ coordinator: MapView.Coordinator
    ) -> (map: MKMapView, chosen: ChosenCountries) {
        let outlines = OfflineCountryOutlines()
        var view = mapView(base: .system(.standard))
        view.countryOutlines = outlines
        let map = makeMap(view, coordinator)
        show(Ground.withinSlovenia, around: Ground.ljubljana, on: map)
        let chosen = ChosenCountries()
        let token = outlines.attach { chosen.codes.append($0) }
        let slovenia = OfflineCountryFixture.country(bytes: Data("SI".utf8))
        outlines.show([slovenia], installed: [], selected: nil, token: token)
        return (map, chosen)
    }

    /// Puts an annotation's view over `map`, which is in no window, so that
    /// MapKit makes none of its own.
    private func cover(_ frame: CGRect, of map: MKMapView, for annotation: any MKAnnotation) -> MKAnnotationView {
        let view = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
        view.frame = frame
        map.addSubview(view)
        return view
    }

    private func tap(at point: CGPoint, on map: MKMapView, _ coordinator: MapView.Coordinator) {
        let recognizer = PlacedTap()
        recognizer.point = point
        map.addGestureRecognizer(recognizer)
        defer { map.removeGestureRecognizer(recognizer) }
        let touch = PlacedTouch(on: map.hitTest(point, with: nil))
        guard coordinator.gestureRecognizer(recognizer, shouldReceive: touch) else { return }
        coordinator.handleRouteTap(recognizer)
    }

    // MARK: Presses

    /// Whether `press` may begin at `point`, by a finger that came down at
    /// `start`.
    private func mayBegin(
        _ press: PlacedPress,
        at point: CGPoint,
        downAt start: CGPoint,
        on map: MKMapView,
        _ coordinator: MapView.Coordinator
    ) -> Bool {
        press.point = point
        let touch = PlacedTouch(on: map.hitTest(start, with: nil))
        return coordinator.gestureRecognizer(press, shouldReceive: touch)
            && coordinator.gestureRecognizerShouldBegin(press)
    }

    /// Asks about `press` at `point`, with an annotation's view there, and with
    /// the location button's pill over that and beside it.
    private func expectThePillKeeps(
        _ press: PlacedPress,
        at point: CGPoint,
        on map: MKMapView,
        _ coordinator: MapView.Coordinator,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let pill = try #require(coordinator.trackingButton, sourceLocation: sourceLocation)
        let side = MapGlassPill.controlSize
        let frame = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
        let held = cover(frame, of: map, for: MKPointAnnotation())
        map.bringSubviewToFront(pill)
        map.addGestureRecognizer(press)
        defer {
            held.removeFromSuperview()
            map.removeGestureRecognizer(press)
        }
        #expect(
            mayBegin(press, at: point, downAt: point, on: map, coordinator),
            "on an annotation alone, it is the press's",
            sourceLocation: sourceLocation
        )

        // As a map panned under it would.
        pill.isUserInteractionEnabled = true
        pill.translatesAutoresizingMaskIntoConstraints = true
        pill.frame = frame
        try #require(coordinator.isOnControl(at: point, in: map), sourceLocation: sourceLocation)
        #expect(
            !mayBegin(press, at: point, downAt: point, on: map, coordinator),
            "under a button, it is the button's",
            sourceLocation: sourceLocation
        )

        // As a control fading out is.
        pill.isUserInteractionEnabled = false
        #expect(
            mayBegin(press, at: point, downAt: point, on: map, coordinator),
            "a button that has gone leaves it to the press",
            sourceLocation: sourceLocation
        )

        // Down on the button's edge, and off it before the press is one.
        pill.isUserInteractionEnabled = true
        pill.frame = frame.offsetBy(dx: side / 2 + 1, dy: 0)
        let start = CGPoint(x: pill.frame.minX + 1, y: point.y)
        try #require(coordinator.isOnControl(at: start, in: map), sourceLocation: sourceLocation)
        try #require(!coordinator.isOnControl(at: point, in: map), sourceLocation: sourceLocation)
        #expect(
            !mayBegin(press, at: point, downAt: start, on: map, coordinator),
            "a finger that slips off a button is still the button's",
            sourceLocation: sourceLocation
        )
    }

    @Test("a press on a button takes hold of no stop under it")
    func aPressOnAButtonTakesHoldOfNoStop() async throws {
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(base: .system(.standard)), coordinator)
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
        let view = mapView(route: Self.route(coordinates: route), base: .system(.standard))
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
