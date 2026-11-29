//
//  MapCoordinatorTests+TrailDraftPreview.swift
//  OpenHikesTests
//
//  What the maker's pins carry, and what the map draws for the card that is
//  up: a number on every pin, a ring on the start of a loop, the dashed line
//  of the leg a card's button would add, and the pin under a stop's card
//  drawn larger.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import Testing

extension MapCoordinatorTests {
    private enum Loop {
        static let longitude: Double = -122.0300
        static let first: Double = 37.3300
        static let second: Double = 37.3330
        static let third: Double = 37.3360
        static let fourth: Double = 37.3390
        /// Off the line, where a pin dropped on open ground stands.
        static let aside: Double = -122.0200

        static func at(_ latitude: Double, _ longitude: Double = longitude) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    private static func loopMaker() -> TrailDraftController {
        let maker = TrailDraftController()
        maker.setEditing(true)
        return maker
    }

    /// The owner's report was a pin that showed a digit or none depending on
    /// where it stood. Every pin has its place in the route now, and a point
    /// added at the end changes no pin before it.
    @Test("every pin carries its number, and adding to the end renumbers none")
    func everyPinIsNumbered() async {
        #if os(iOS)
        let maker = Self.loopMaker()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(trailMaker: maker), coordinator)
        defer { detach(map) }
        for latitude in [Loop.first, Loop.second, Loop.third] { maker.appendWaypoint(at: Loop.at(latitude)) }
        await settle(until: "three pins to be drawn") { coordinator.trailDraftAnnotations.count == 3 }
        let pins = coordinator.trailDraftAnnotations
        #expect(pins.map(\.number) == [1, 2, 3])

        maker.appendWaypoint(at: Loop.at(Loop.fourth))

        await settle(until: "the fourth pin to be drawn") { coordinator.trailDraftAnnotations.count == 4 }
        #expect(coordinator.trailDraftAnnotations.map(\.number) == [1, 2, 3, 4])
        #expect(zip(pins, coordinator.trailDraftAnnotations).allSatisfy { $0 === $1 })
        #endif
    }

    @Test("a stop put in before others renumbers the ones after it, in place")
    func anInsertRenumbersWhatFollows() async throws {
        #if os(iOS)
        let maker = Self.loopMaker()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(trailMaker: maker), coordinator)
        defer { detach(map) }
        for latitude in [Loop.first, Loop.third] { maker.appendWaypoint(at: Loop.at(latitude)) }
        await settle(until: "two pins to be drawn") { coordinator.trailDraftAnnotations.count == 2 }
        let last = try #require(coordinator.trailDraftAnnotations.last)
        let leg = try #require(maker.draft.legs.first?.ends)

        maker.addStop(at: Loop.at(Loop.second), preferringLeg: leg)

        await settle(until: "the new pin to be drawn") { coordinator.trailDraftAnnotations.count == 3 }
        #expect(coordinator.trailDraftAnnotations.map(\.number) == [1, 2, 3])
        #expect(coordinator.trailDraftAnnotations.last === last, "the same pin, with a new number")
        #endif
    }

    /// A loop is drawn on the pin it is true of, so a closed route has no
    /// second pin standing on its first.
    @Test("the start of a loop wears the ring, and no pin is added for the way back")
    func theStartOfALoopIsRinged() async {
        #if os(iOS)
        let maker = Self.loopMaker()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(trailMaker: maker), coordinator)
        defer { detach(map) }
        maker.appendWaypoint(at: Loop.at(Loop.first))
        maker.appendWaypoint(at: Loop.at(Loop.second, Loop.aside))
        maker.appendWaypoint(at: Loop.at(Loop.third))
        await settle(until: "the open route to be drawn") { coordinator.trailDraftLegs.count == 2 }
        #expect(coordinator.trailDraftAnnotations.allSatisfy { !$0.returnsHere })

        maker.setReturnsToStart(true)

        await settle(until: "the way back to be drawn") { coordinator.trailDraftLegs.count == 3 }
        #expect(coordinator.trailDraftAnnotations.map(\.returnsHere) == [true, false, false])
        #expect(coordinator.trailDraftOverlays.count == 3, "one line per leg, the way back included")

        maker.setReturnsToStart(false)

        await settle(until: "the way back to be taken down") { coordinator.trailDraftLegs.count == 2 }
        #expect(coordinator.trailDraftAnnotations.allSatisfy { !$0.returnsHere })
        #endif
    }

    @Test("a card that would add a stop draws the leg it would add, dashed, and takes it down with the card")
    func theCardsLegIsDrawnDashed() async throws {
        #if os(iOS)
        let maker = Self.loopMaker()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(trailMaker: maker), coordinator)
        defer { detach(map) }
        for latitude in [Loop.first, Loop.second, Loop.third] { maker.appendWaypoint(at: Loop.at(latitude)) }
        await settle(until: "the route to be drawn") { coordinator.trailDraftLegs.count == 2 }
        #expect(coordinator.trailDraftPreview.line == nil)

        maker.dropPin(TrailDraftDroppedPinSpot(coordinate: Loop.at(Loop.fourth, Loop.aside), leg: nil))

        await settle(until: "the dashed line to be drawn") { coordinator.trailDraftPreview.line != nil }
        let line = try #require(coordinator.trailDraftPreview.line)
        #expect(line.pointCount == 2, "from the last point to the pin")
        let renderer = try #require(coordinator.mapView(map, rendererFor: line) as? MKPolylineRenderer)
        #expect(renderer.lineDashPattern?.isEmpty == false)
        #expect(!coordinator.trailDraftOverlays.contains(line), "it is no leg of the route")

        maker.select(nil)

        await settle(until: "the dashed line to be taken down") { coordinator.trailDraftPreview.line == nil }
        #expect(!map.overlays.contains { $0 === line })
        #endif
    }

    /// Apple Maps enlarges the marker whose card is open. The maker's pins
    /// are never left selected in MapKit, so the size is read off the card.
    @Test("the pin whose card is up is drawn larger, and goes back when the card closes")
    func theSelectedPinIsLarger() async throws {
        #if os(iOS)
        let maker = Self.loopMaker()
        let coordinator = MapView.Coordinator()
        let map = makeMap(mapView(trailMaker: maker), coordinator)
        defer { detach(map) }
        for latitude in [Loop.first, Loop.second, Loop.third] { maker.appendWaypoint(at: Loop.at(latitude)) }
        await settle(until: "three pins to be drawn") { coordinator.trailDraftAnnotations.count == 3 }
        let pins = coordinator.trailDraftAnnotations
        let chosen = try #require(pins.dropFirst().first)

        maker.select(.stop(chosen.waypointID))

        await settle(until: "the map to hear which stop the card is on") {
            coordinator.trailDraftPreview.selectedStop == chosen.waypointID
        }
        #expect(coordinator.trailDraftPinTransform(for: chosen) != .identity)
        #expect(coordinator.trailDraftPinTransform(for: pins[0]) == .identity)

        maker.select(nil)

        await settle(until: "the card to be down") { coordinator.trailDraftPreview.selectedStop == nil }
        #expect(coordinator.trailDraftPinTransform(for: chosen) == .identity)
        #endif
    }
}
