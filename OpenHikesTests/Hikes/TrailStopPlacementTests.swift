//
//  TrailStopPlacementTests.swift
//  OpenHikesTests
//
//  Where *Add Stop* puts a spot: into the leg it is on, and otherwise onto the
//  end of the route — and what the card promises about it beforehand.
//
//  The rule these replaced put every stop into the nearest leg, and
//  ``theLoopThatWouldNotClose()`` is the route that showed what that costs.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail stop placement")
struct TrailStopPlacementTests {
    /// One line of longitude, and two distances off it: beside the line, as a
    /// hut stands beside a path, and well away from it.
    private enum Line {
        static let longitude: Double = -122.03
        static let south: Double = 37.3300
        static let middle: Double = 37.3320
        static let north: Double = 37.3340
        static let far: Double = 37.3400
        /// About forty metres east of the line.
        static let beside: Double = -122.02955
        /// The better part of a kilometre east of it.
        static let away: Double = -122.02
    }

    private static func coordinate(_ latitude: Double, _ longitude: Double = Line.longitude) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private static func drawn(_ latitudes: [Double]) -> TrailDraft {
        let draft = TrailDraft()
        for latitude in latitudes { draft.append(coordinate(latitude)) }
        return draft
    }

    // MARK: - The rule

    @Test("an open field is filled before anything else, the start first")
    func openFieldsComeFirst() {
        let draft = TrailDraft()
        #expect(draft.placement(ofStopAt: Self.coordinate(Line.south)) == .field(.start))

        draft.addStop(Self.coordinate(Line.south))
        #expect(draft.placement(ofStopAt: Self.coordinate(Line.north)) == .field(.end))
    }

    @Test("a press on a leg goes into that leg")
    func aPressOnALegGoesIntoIt() {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let spot = Self.coordinate(37.3330, Line.beside)

        #expect(draft.placement(ofStopAt: spot, preferringLeg: 1) == .leg(1))

        draft.addStop(spot, named: "Aimed", preferringLeg: 1)
        #expect(draft.waypoints.map(\.name) == ["", "", "Aimed", ""])
    }

    /// A dropped pin outlives the legs around it, and the leg it went down on
    /// may be gone by the time its button is pressed.
    @Test("a leg that has gone is no leg, and the stop goes on the end")
    func aGoneLegIsNoLeg() {
        let draft = Self.drawn([Line.south, Line.north])
        #expect(draft.placement(ofStopAt: Self.coordinate(Line.middle), preferringLeg: 7) == .end)
    }

    /// The whole of the change: no thumb on a leg and no reach given, so
    /// however near the line the spot stands it is the new end.
    @Test("a press off the line becomes the new end")
    func aPressOffTheLineExtends() {
        let draft = Self.drawn([Line.south, Line.north])
        let spot = Self.coordinate(Line.middle, Line.beside)

        #expect(draft.placement(ofStopAt: spot) == .end)

        draft.addStop(spot, named: "Spring")
        #expect(draft.waypoints.last?.name == "Spring")
    }

    /// A place has no thumb on it, so it is judged on the ground.
    @Test("a place standing on the line goes into the leg it stands on")
    func aPlaceOnTheLineGoesIn() {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let hut = Self.coordinate(37.3330, Line.beside)

        #expect(draft.placement(ofStopAt: hut, onLineWithin: TrailDraft.onLineMeters) == .leg(1))
    }

    @Test("a place away from the line becomes the new end")
    func aPlaceOffTheLineExtends() {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let summit = Self.coordinate(37.3330, Line.away)

        #expect(draft.placement(ofStopAt: summit, onLineWithin: TrailDraft.onLineMeters) == .end)
    }

    /// The route list's *Add Stop* row gives the maker neither a leg nor a
    /// reach, so its search never puts a stop between two others.
    @Test("a place picked in the list's search becomes the new end, even on the line")
    func aSearchedPlaceExtends() {
        let maker = TrailDraftController()
        maker.setEditing(true)
        for latitude in [Line.south, Line.middle, Line.north] { maker.addStop(at: Self.coordinate(latitude)) }
        let hut = Self.coordinate(37.3330, Line.beside)
        // The premise: a card on the same place would put it into a leg.
        #expect(maker.draft.placement(ofStopAt: hut, onLineWithin: TrailDraft.onLineMeters) == .leg(1))

        maker.addStop(at: hut, named: "Hut")

        #expect(maker.draft.waypoints.map(\.name) == ["", "", "", "Hut"])
    }

    /// The owner's report: four points round three quarters of a circle, and
    /// a fifth put down to carry it on towards the start. The nearest leg to
    /// it is the *first* one, so the old rule made it the first stop and the
    /// route doubled back to reach it.
    @Test("a point past the end of three quarters of a circle carries the circle on")
    func theLoopThatWouldNotClose() {
        let center = Self.coordinate(37.33)
        let radius = 0.01
        func point(_ north: Double, _ east: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(
                latitude: center.latitude + radius * north,
                longitude: center.longitude + radius * east
            )
        }
        let draft = TrailDraft()
        for corner in [point(1, 0), point(0, 1), point(-1, 0), point(0, -1)] { draft.append(corner) }
        let before = draft.waypoints.map(\.id)
        let fifth = point(0.82, -0.57)
        // The premise: it is the first leg that runs nearest.
        #expect(draft.nearestLeg(to: fifth)?.index == 0)

        #expect(draft.placement(ofStopAt: fifth) == .end)
        draft.addStop(fifth, named: "Fifth")

        #expect(draft.waypoints.dropLast().map(\.id) == before, "the four already down keep their order")
        #expect(draft.waypoints.last?.name == "Fifth")
        #expect(draft.role(ofWaypointAt: 4) == .end)
    }

    // MARK: - Said before it is done

    @Test("the card says where a stop will go, by the pins' numbers")
    func theHintNamesThePins() {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        #expect(draft.placementHint(for: .leg(1)) == "Between 2 and 3")
        #expect(draft.placementHint(for: .end) == "New end of the route")
        #expect(draft.placementHint(for: .field(.end)) == nil, "the open row already says it")

        draft.setReturnsToStart(true)
        #expect(draft.placementHint(for: .end) == "Last stop before the way back")
        #expect(draft.placementHint(for: .leg(2)) == "Between 3 and 1", "the way back runs to the first pin")
    }

    @Test("the dashed line runs from the point before the stop, through it, to the point after")
    func thePreviewJoinsTheNeighbors() {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let spot = Self.coordinate(Line.far, Line.beside)

        let onward = draft.previewCoordinates(for: .end, ofStopAt: spot)
        #expect(onward.map(\.latitude) == [Line.north, Line.far])

        let between = draft.previewCoordinates(for: .leg(0), ofStopAt: spot)
        #expect(between.map(\.latitude) == [Line.south, Line.far, Line.middle])

        draft.setReturnsToStart(true)
        let beforeTheWayBack = draft.previewCoordinates(for: .end, ofStopAt: spot)
        #expect(beforeTheWayBack.map(\.latitude) == [Line.north, Line.far, Line.south])
    }

    // MARK: - Where a loop closes

    @Test("a spot beside the start closes an open route of three points or more")
    func aSpotBesideTheStartCloses() {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let besideTheStart = Self.coordinate(Line.south + 0.0005)
        #expect(draft.closesLoop(at: besideTheStart))
        #expect(!draft.closesLoop(at: Self.coordinate(Line.far)), "further than a loop's two ends may stand apart")

        draft.setReturnsToStart(true)
        #expect(!draft.closesLoop(at: besideTheStart), "it is closed already")

        let short = Self.drawn([Line.south, Line.north])
        #expect(!short.closesLoop(at: besideTheStart), "two points make a way out, not a loop")
    }

    // MARK: - The card

    /// *Close Loop* leads on this card and the dashed line is its way back.
    /// *Add Stop* stands beside it and still extends the route to the pin,
    /// which the card has to say — and say by the button's name, since under
    /// two buttons a bare hint would be read as the first one's.
    @Test("a pin dropped beside the start offers the loop, and still says where Add Stop would go")
    func thePinBesideTheStartOffersTheLoop() throws {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let pin = TrailDraftDroppedPinSpot(coordinate: Self.coordinate(Line.south + 0.0005), leg: nil)

        let card = try #require(TrailPlaceCard(.droppedPin, in: draft, droppedPin: pin))

        #expect(card.offersClosingLoop)
        #expect(card.previewLine.map(\.latitude) == [Line.north, Line.south])
        #expect(card.placementHint == "Add Stop: New end of the route")

        // And what it promises is what the button does.
        draft.addStop(pin.clCoordinate)
        #expect(draft.waypoints.last?.latitude == Line.south + 0.0005)
        #expect(!draft.returnsToStart)
    }

    @Test("beside the start and on a leg, the card names the pins Add Stop would go between")
    func thePinBesideTheStartOnALeg() throws {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let leg = try #require(draft.legs.first?.ends)
        let pin = TrailDraftDroppedPinSpot(coordinate: Self.coordinate(Line.south + 0.0005), leg: leg)

        let card = try #require(TrailPlaceCard(.droppedPin, in: draft, droppedPin: pin))

        #expect(card.offersClosingLoop)
        #expect(card.placementHint == "Add Stop: Between 1 and 2")
    }

    @Test("a pin dropped anywhere else says where its stop will go")
    func aPinElsewhereSaysWhere() throws {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let pin = TrailDraftDroppedPinSpot(coordinate: Self.coordinate(Line.far), leg: nil)

        let card = try #require(TrailPlaceCard(.droppedPin, in: draft, droppedPin: pin))

        #expect(!card.offersClosingLoop)
        #expect(card.placementHint == "New end of the route")
        #expect(card.previewLine.map(\.latitude) == [Line.north, Line.far])
    }

    @Test("a pin dropped on a leg says which pins it will stand between")
    func aPinOnALegSaysBetween() throws {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let leg = try #require(draft.legs.last?.ends)
        let pin = TrailDraftDroppedPinSpot(coordinate: Self.coordinate(37.3330), leg: leg)

        let card = try #require(TrailPlaceCard(.droppedPin, in: draft, droppedPin: pin))

        #expect(card.placementHint == "Between 2 and 3")
    }

    @Test("only the start's own card offers to close the loop")
    func theStartsCardOffersTheLoop() throws {
        let draft = Self.drawn([Line.south, Line.middle, Line.north])
        let start = try #require(TrailPlaceCard(.stop(draft.waypoints[0].id), in: draft, droppedPin: nil))
        let stop = try #require(TrailPlaceCard(.stop(draft.waypoints[1].id), in: draft, droppedPin: nil))

        #expect(start.offersClosingLoop)
        #expect(start.previewLine.map(\.latitude) == [Line.north, Line.south])
        #expect(!stop.offersClosingLoop)
        #expect(stop.previewLine.isEmpty)

        draft.setReturnsToStart(true)
        let closed = try #require(TrailPlaceCard(.stop(draft.waypoints[0].id), in: draft, droppedPin: nil))
        #expect(!closed.offersClosingLoop, "there is nothing left to close")
    }
}
