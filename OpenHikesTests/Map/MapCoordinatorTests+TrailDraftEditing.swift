//
//  MapCoordinatorTests+TrailDraftEditing.swift
//  OpenHikesTests
//
//  The two edits that can only be made on the map: a stop added from a pin
//  dropped on a leg goes *into* that leg, and a press on a pin takes hold of it.
//  Where a thumb lands relative to what MapKit draws decides both, so a real
//  `MKMapView` is aimed at a fixture and a point converted through it.
//
//  Most of these make the calls the press makes and not the press itself, whose
//  steps are `MapPressDragTests`'.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing

extension MapCoordinatorTests {
    /// A short line of longitude near Cupertino, framed so a screen point
    /// converts to somewhere on it.
    private enum Drawn {
        static let longitude: Double = -122.0300
        static let center: Double = 37.3350
        static let span: Double = 0.02
        static let south: Double = 37.3300
        static let north: Double = 37.3400
    }

    private static func drawnRegion() -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: Drawn.center,
                longitude: Drawn.longitude
            ),
            span: MKCoordinateSpan(latitudeDelta: Drawn.span, longitudeDelta: Drawn.span)
        )
    }

    private static func drawnCoordinate(
        _ latitude: Double,
        _ longitude: Double = Drawn.longitude
    ) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// A map with the maker open and a two-point line drawn straight down the
    /// middle of it, already on screen.
    private func drawnLine(
        _ coordinator: MapView.Coordinator
    ) async -> MKMapView {
        let map = makeMap(mapView(), coordinator)
        map.setRegion(Self.drawnRegion(), animated: false)
        trailMaker.setEditing(true)
        trailMaker.addStop(at: Self.drawnCoordinate(Drawn.south))
        trailMaker.addStop(at: Self.drawnCoordinate(Drawn.north))
        await settle(until: "the drawn line to reach the map") {
            coordinator.trailDraftOverlays.count == 1
                && coordinator.trailDraftAnnotations.count == 2
        }
        return map
    }

    // MARK: Pressing on a leg

    @Test("a press on a drawn leg puts a point into it")
    func pressOnALegInserts() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }

        // The middle of the map is the middle of the line.
        let onTheLeg = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
        #expect(coordinator.trailDraftLeg(at: onTheLeg, in: map) == trailMaker.draft.legs.first?.ends)

        // The pin remembers the leg by its ends, and *Add Stop* puts the point
        // into it: see ``TrailDraftDroppedPinSpot/leg``.
        #expect(coordinator.dropTrailDraftPin(at: onTheLeg, in: map))
        let spot = try #require(trailMaker.droppedPin)
        #expect(spot.leg == trailMaker.draft.legs.first?.ends, "the press did not remember the leg it landed on")
        trailMaker.addStop(at: spot.clCoordinate, preferringLeg: spot.leg)

        #expect(trailMaker.draft.waypoints.count == 3)
        let inserted = try #require(trailMaker.draft.waypoints.dropFirst().first)
        #expect(inserted.latitude > Drawn.south)
        #expect(inserted.latitude < Drawn.north)
        #endif
    }

    /// *Add Stop* then fills an open field, or puts the stop on the end of the
    /// route.
    @Test("a press away from every leg carries no leg")
    func pressAwayFromALegCarriesNoLeg() throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(), coordinator)
        defer { detach(map) }
        map.setRegion(Self.drawnRegion(), animated: false)
        trailMaker.setEditing(true)

        // No line drawn at all, so nothing can be pressed on.
        let anywhere = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
        #expect(coordinator.trailDraftLeg(at: anywhere, in: map) == nil)
        #expect(coordinator.dropTrailDraftPin(at: anywhere, in: map))
        let spot = try #require(trailMaker.droppedPin)
        #expect(spot.leg == nil)
        #endif
    }

    @Test("a tap well off the line is not a tap on its leg")
    func tapOffTheLine() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }

        let far = CGPoint(x: map.bounds.maxX - 10, y: map.bounds.midY)
        #expect(coordinator.trailDraftLeg(at: far, in: map) == nil)
        #endif
    }

    // MARK: Pressing a pin

    @Test("a press on a pin finds the waypoint under it")
    func pressFindsAWaypoint() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }

        let onTheFirstPin = map.convert(
            Self.drawnCoordinate(Drawn.south),
            toPointTo: map
        )
        #expect(coordinator.trailDraftWaypointIndex(at: onTheFirstPin, in: map) == 0)

        let onTheSecond = map.convert(Self.drawnCoordinate(Drawn.north), toPointTo: map)
        #expect(coordinator.trailDraftWaypointIndex(at: onTheSecond, in: map) == 1)
        #endif
    }

    /// *Edit Route*'s handles go by the same search, and count on the first
    /// being taken: see `aLoopsHandles()`.
    @Test("of two pins on one spot, a press takes the first")
    func pressOnTwoPinsTakesTheFirst() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }
        let shared = Self.drawnCoordinate(Drawn.north)
        trailMaker.addStop(at: shared)
        await settle(until: "the third pin to reach the map") { coordinator.trailDraftCoordinates.count == 3 }

        let onBoth = map.convert(shared, toPointTo: map)

        #expect(coordinator.trailDraftWaypointIndex(at: onBoth, in: map) == 1)
        #endif
    }

    @Test("a press between the pins takes hold of neither")
    func pressBetweenPinsHoldsNothing() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }

        let halfway = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
        #expect(coordinator.trailDraftWaypointIndex(at: halfway, in: map) == nil)
        #expect(!coordinator.beginTrailDraftDrag(at: halfway, in: map))
        #endif
    }

    /// `MKAnnotationView.isDraggable` would move only the pin: here the line
    /// follows the finger too.
    @Test("dragging a pin moves it and bends the leg it is an end of")
    func draggingMovesThePinAndTheLine() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }

        let onTheSecondPin = map.convert(
            Self.drawnCoordinate(Drawn.north),
            toPointTo: map
        )
        #expect(coordinator.beginTrailDraftDrag(at: onTheSecondPin, in: map))
        // The map stops moving under a point that is moving over it.
        #expect(!map.isScrollEnabled)

        let moved = CGPoint(x: map.bounds.midX + 60, y: map.bounds.midY - 60)
        coordinator.moveTrailDraftDrag(to: moved, in: map)
        let held = try #require(trailMaker.draft.drag)
        #expect(held.index == 1)

        // The pin and the line both follow, and the list does not.
        await settle(until: "the held point to be drawn where it is held") {
            coordinator.trailDraftAnnotations.last?.coordinate.latitude == held.latitude
        }
        let bent = try #require(coordinator.trailDraftOverlays.first)
        #expect(bent.pointCount == 2, "a leg being dragged is a straight rubber band")
        #expect(
            trailMaker.draft.waypoints[1].latitude == Drawn.north,
            "the drawing itself does not change until the finger lifts"
        )

        coordinator.endTrailDraftDrag(on: map)

        #expect(map.isScrollEnabled, "the map gets its own gestures back")
        #expect(trailMaker.draft.drag == nil)
        #expect(trailMaker.draft.waypoints[1].latitude == held.latitude)
        #endif
    }

    @Test("a cancelled drag puts the pin back and hands the map its gestures")
    func cancellingADragPutsItBack() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }

        let onTheSecondPin = map.convert(
            Self.drawnCoordinate(Drawn.north),
            toPointTo: map
        )
        #expect(coordinator.beginTrailDraftDrag(at: onTheSecondPin, in: map))
        coordinator.moveTrailDraftDrag(
            to: CGPoint(x: map.bounds.midX + 60, y: map.bounds.midY),
            in: map
        )

        coordinator.cancelTrailDraftDrag(on: map)

        #expect(map.isScrollEnabled)
        #expect(trailMaker.draft.drag == nil)
        #expect(trailMaker.draft.waypoints[1].latitude == Drawn.north)
        await settle(until: "the pin to be drawn back where it was") {
            coordinator.trailDraftAnnotations.last?.coordinate.latitude == Drawn.north
        }
        #endif
    }

    @Test("a press the hiker did not end puts the pin back")
    func aPressTakenAwayPutsThePinBack() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }
        let press = PlacedPress(inPlaceOf: try #require(coordinator.trailDraftDragRecognizer), of: coordinator)
        map.addGestureRecognizer(press)
        press.hold(at: map.convert(Self.drawnCoordinate(Drawn.north), toPointTo: map))
        await settle(until: "the press to take hold of the pin") { trailMaker.draft.drag != nil }
        press.drag(to: CGPoint(x: map.bounds.midX + 60, y: map.bounds.midY))
        await settle(until: "the pin to follow the finger") {
            trailMaker.draft.drag.map { $0.latitude != Drawn.north } ?? false
        }
        #expect(!map.isScrollEnabled)

        press.takeAway()

        await settle(until: "the map to scroll again") { map.isScrollEnabled }
        #expect(trailMaker.draft.drag == nil)
        #expect(trailMaker.draft.waypoints[1].latitude == Drawn.north)
        #endif
    }

    @Test("a finger still down as the maker closes moves nothing, and the map scrolls once it lifts")
    func closingTheMakerUnderAFinger() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }
        let onTheSecondPin = map.convert(Self.drawnCoordinate(Drawn.north), toPointTo: map)
        #expect(coordinator.beginTrailDraftDrag(at: onTheSecondPin, in: map))
        let moved = CGPoint(x: map.bounds.midX + 60, y: map.bounds.midY)
        coordinator.moveTrailDraftDrag(to: moved, in: map)

        trailMaker.setEditing(false)
        coordinator.moveTrailDraftDrag(to: moved, in: map)
        coordinator.endTrailDraftDrag(on: map)

        #expect(map.isScrollEnabled)
        #expect(trailMaker.draft.waypoints[1].latitude == Drawn.north)
        #endif
    }

    /// Or a press would take panning and zooming from the map.
    @Test("the drag recognizer refuses to begin away from a pin")
    func theRecognizerRefusesAwayFromAPin() async throws {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }
        let recognizer = try #require(coordinator.trailDraftDragRecognizer)

        // Its own tap recognizer is never refused, whatever is underneath it.
        let tap = try #require(coordinator.routeTapRecognizer)
        #expect(coordinator.gestureRecognizerShouldBegin(tap))
        // A recognizer that has seen no touch reports the origin, the top corner
        // of a map whose two pins are down its middle.
        #expect(!coordinator.gestureRecognizerShouldBegin(recognizer))
        #endif
    }

    @Test("nothing is taken hold of while the maker is closed")
    func noDragWhileClosed() async {
        #if os(iOS)
        let coordinator = MapView.Coordinator()
        let map = await drawnLine(coordinator)
        defer { detach(map) }
        let onTheFirstPin = map.convert(
            Self.drawnCoordinate(Drawn.south),
            toPointTo: map
        )
        trailMaker.setEditing(false)
        await settle(until: "the line to be taken down") {
            coordinator.trailDraftCoordinates.isEmpty
        }

        #expect(coordinator.trailDraftWaypointIndex(at: onTheFirstPin, in: map) == nil)
        #expect(!coordinator.beginTrailDraftDrag(at: onTheFirstPin, in: map))
        #endif
    }
}
