//
//  TrailStopSlotTests.swift
//  OpenHikesTests
//
//  The route list as Apple Maps draws it: two empty fields to start with,
//  *Add Stop* going where a stop belongs, and a time on every route.
//
//  None of this is visible in the points themselves. A lone point is a start
//  or a destination depending on which field it was put in, a stop added from
//  the map lands in a leg rather than on the end, and the time is read off the
//  mode's pace unless Apple Maps said otherwise — all decided here, where a
//  suite can see it without a map.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@MainActor
@Suite("Trail stop slots")
struct TrailStopSlotTests {
    private enum Line {
        static let longitude: Double = -122.03
        static let south: Double = 37.3300
        static let middle: Double = 37.3320
        static let north: Double = 37.3340
        /// Beside the line rather than on it, where a tap on the map lands.
        static let aside: Double = -122.0295
    }

    private static func coordinate(_ latitude: Double, _ longitude: Double = Line.longitude) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    // MARK: Two empty fields

    @Test("an empty draft is two open fields")
    func anEmptyDraftIsTwoOpenFields() {
        #expect(TrailDraft().slots == [.open(.start), .open(.end)])
    }

    @Test("the first point fills the start, and the destination stays open")
    func theFirstPointIsTheStart() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))

        #expect(draft.slots.count == 2)
        #expect(draft.slots.last == .open(.end))
        #expect(draft.role(ofWaypointAt: 0) == .start)
    }

    /// A hiker who knows where they are going and not yet where from fills the
    /// destination first, and it has to stay the destination.
    @Test("filling the destination first leaves the start open")
    func theDestinationCanComeFirst() {
        let draft = TrailDraft()
        draft.fill(.end, with: Self.coordinate(Line.north), named: "Hut")

        #expect(draft.startIsOpen)
        #expect(draft.slots.first == .open(.start))
        #expect(draft.role(ofWaypointAt: 0) == .end)

        draft.addStop(Self.coordinate(Line.south))

        #expect(draft.waypoints.map(\.name) == ["", "Hut"], "the new point went into the start field")
        #expect(!draft.startIsOpen)
        #expect(draft.slots.allSatisfy { $0.waypointIndex != nil })
    }

    @Test("a field that is not open is not filled")
    func aFilledFieldIsNotFilledAgain() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))

        draft.fill(.start, with: Self.coordinate(Line.north))

        #expect(draft.waypoints.count == 1)
        #expect(draft.waypoints.first?.latitude == Line.south)
    }

    /// Deleting the start of a two-point route opens the start field again, as
    /// in Apple Maps; what is left is still the destination.
    @Test("deleting the start leaves the destination in its field")
    func deletingTheStartOpensItsField() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))

        draft.remove(atOffsets: IndexSet(integer: 0))

        #expect(draft.startIsOpen)
        #expect(draft.slots == [.open(.start), .point(index: 0, id: draft.waypoints[0].id)])
    }

    @Test("deleting the destination leaves the start in its field")
    func deletingTheDestinationOpensItsField() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))

        draft.remove(atOffsets: IndexSet(integer: 1))

        #expect(!draft.startIsOpen)
        #expect(draft.slots.last == .open(.end))
    }

    // MARK: Add Stop

    /// The owner's rule since the loop that would not close: a spot that is
    /// not on the drawn line becomes the new end of it. See
    /// `TrailStopPlacement.swift`, and `TrailStopPlacementTests` for the rest.
    @Test("a stop added off the drawn line becomes the new end")
    func aStopOffTheLineExtendsTheRoute() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))

        draft.addStop(Self.coordinate(Line.middle, Line.aside), named: "Spring")

        #expect(draft.waypoints.count == 3)
        #expect(draft.waypoints.last?.name == "Spring", "after the two ends, not between them")
    }

    /// The case the old rule got wrong: past the far end the nearest leg is
    /// the last one, and the stop went in before the destination it was
    /// meant to follow.
    @Test("a stop beyond the destination is the new destination")
    func aStopPastTheEndIsTheNewEnd() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.middle))

        draft.addStop(Self.coordinate(Line.north), named: "Beyond")

        #expect(draft.waypoints.last?.name == "Beyond")
        #expect(draft.waypoints[1].latitude == Line.middle, "the old destination is a stop on the way")
    }

    @Test("the leg a thumb landed on wins over the nearest one")
    func thePreferredLegWins() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.middle))
        draft.append(Self.coordinate(Line.north))

        draft.addStop(Self.coordinate(Line.south, Line.aside), named: "Aimed", preferringLeg: 1)

        #expect(draft.waypoints[2].name == "Aimed")
    }

    // MARK: Time

    @Test("a leg with no estimate is timed at the mode's pace")
    func legsAreTimedAtTheModesPace() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        let expected = draft.distanceMeters / TrailTravelMode.hiking.paceMetersPerSecond

        #expect(draft.travelTime.isApproximatelyEqual(to: expected, absoluteTolerance: 0.001))

        draft.setTravelMode(.cycling)
        #expect(draft.travelTime < expected, "a bicycle is faster than boots")
    }

    @Test("Apple Maps' own estimate is used where it gave one")
    func aRoutersEstimateWins() throws {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        let ends = try #require(draft.legs.first?.ends)
        draft.beginRouting([ends])

        draft.apply(
            TrailLegRoute(coordinates: ends.straightCoordinates, distanceMeters: 500, snap: .snapped, travelTime: 42),
            to: ends
        )

        #expect(draft.travelTime == 42)
    }

    // MARK: Choosing a route

    @Test("choosing an alternative swaps it with the drawn route")
    func choosingAnAlternativeSwapsIt() throws {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        let ends = try #require(draft.legs.first?.ends)
        let detour = TrailLegPath(
            coordinates: [ends.start, RouteCoordinate(latitude: Line.middle, longitude: Line.aside), ends.end],
            distanceMeters: 900,
            travelTime: 700
        )
        draft.beginRouting([ends])
        draft.apply(
            TrailLegRoute(
                coordinates: ends.straightCoordinates,
                distanceMeters: 450,
                snap: .snapped,
                travelTime: 300,
                alternatives: [detour]
            ),
            to: ends
        )

        draft.chooseAlternative(0, forLegAt: 0)

        let leg = try #require(draft.legs.first)
        #expect(leg.path == detour)
        #expect(leg.alternatives.first?.distanceMeters == 450)
        #expect(draft.distanceMeters == 900, "the length follows the route drawn")
    }

    @Test("an alternative that is not there changes nothing")
    func aMissingAlternativeChangesNothing() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        let before = draft.legs

        draft.chooseAlternative(0, forLegAt: 0)
        draft.chooseAlternative(0, forLegAt: 5)

        #expect(draft.legs == before)
    }

    // MARK: A drag

    /// What iOS 27's list reports — these rows, in front of that one — as the
    /// order the list now stands in. The drag itself is
    /// `TrailMakerUITests.testReorderingThePoints`; only a simulator can press.
    @Test("a drop puts the dragged rows in front of the target, or last")
    func aDropRearrangesTheRows() {
        let rows = ["a", "b", "c", "d"]

        #expect(TrailStopSlot.rearranged(rows, moving: ["c"], before: "b") == ["a", "c", "b", "d"])
        #expect(TrailStopSlot.rearranged(rows, moving: ["a"], before: "c") == ["b", "a", "c", "d"])
        #expect(TrailStopSlot.rearranged(rows, moving: ["b"], before: nil) == ["a", "c", "d", "b"])
        #expect(
            TrailStopSlot.rearranged(rows, moving: ["b"], before: "b") == ["a", "c", "d", "b"],
            "a moving target is the end"
        )
    }

    @Test("the points take the order the rows were dragged into")
    func arrangingTheRowsReordersThePoints() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        draft.append(Self.coordinate(Line.middle, Line.aside))
        let ids = draft.waypoints.map(\.id)

        draft.arrangeRows([ids[2], ids[0], ids[1]].map(\.uuidString))

        #expect(draft.waypoints.map(\.id) == [ids[2], ids[0], ids[1]])
        #expect(draft.legs.map(\.id) == [ids[0], ids[1]], "the line is rebuilt in the new order")
        #expect(draft.role(ofWaypointAt: 0) == .start)
    }

    /// The fields are named by where they stand: a lone start dragged under
    /// the open destination field becomes the destination, with the start
    /// open above it — and dragged back over it, the start again.
    @Test("a lone point dragged past its open field swaps ends")
    func aLonePointSwapsEndsWithItsField() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        let point = draft.waypoints[0].id
        #expect(draft.slots == [.point(index: 0, id: point), .open(.end)])

        draft.arrangeRows([TrailStopSlot.open(.end).id, point.uuidString])

        #expect(draft.startIsOpen)
        #expect(draft.role(ofWaypointAt: 0) == .end)
        #expect(draft.slots == [.open(.start), .point(index: 0, id: point)])

        draft.arrangeRows([point.uuidString, TrailStopSlot.open(.start).id])

        #expect(!draft.startIsOpen)
        #expect(draft.slots == [.point(index: 0, id: point), .open(.end)])
    }

    @Test("an order that does not name every point once changes nothing")
    func aPartialOrderChangesNothing() {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        let before = draft.waypoints

        draft.arrangeRows([before[1].id.uuidString])
        draft.arrangeRows([before[1].id.uuidString, before[1].id.uuidString])

        #expect(draft.waypoints == before)
    }

    // MARK: What wakes the list

    /// The maker's screen builds its list from ``TrailDraft/slots`` and nothing
    /// else, so this is the whole of what rebuilds it. A name landing and a
    /// stop being moved rewrite the points without adding or taking away a
    /// row, and must leave it alone; the rows read those themselves.
    @Test("naming or moving a stop leaves the rows alone, and adding one does not")
    func onlyARowComingOrGoingWakesTheList() async throws {
        let draft = TrailDraft()
        draft.addStop(Self.coordinate(Line.south))
        draft.addStop(Self.coordinate(Line.north))
        let rows = ObservationCounter { _ = draft.slots }
        await rows.settle()

        let first = try #require(draft.waypoints.first)
        draft.describe(waypointWith: first.id, as: "Lurdy Ház")
        draft.move(waypointAt: 1, to: Self.coordinate(Line.north, Line.aside))
        await rows.settle()
        // Precondition for the zero below: both writes really happened.
        #expect(draft.name(ofWaypointAt: 0) == "Lurdy Ház")
        #expect(draft.waypoints[1].longitude == Line.aside)
        #expect(rows.count == 0, "nothing came or went")

        draft.addStop(Self.coordinate(Line.middle, Line.aside))
        await rows.settle()
        #expect(rows.count == 1, "a stop coming is a row coming")
    }
}
