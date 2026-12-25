//
//  TrailDraftRoutingTests+Editing.swift
//  OpenHikesTests
//
//  What editing a drawn line costs on the wire.
//
//  The rule is *one question per leg, once*. Editing rearranges the list
//  underneath the legs, and every operation could plausibly re-ask for all of
//  them: a reorder that keyed legs on their position rather than on their two
//  ends would ask about every leg after the one that moved, a drag that asked
//  per frame would spend a request a sixtieth of a second, and putting a
//  deleted stop back would read its legs' graph again if no router kept them.
//
//  None of those is visible on screen — the line ends up right either way —
//  and all of them are visible to a volunteer-run API that has already
//  rate-limited this app in the field. So they are pinned here, by *which*
//  legs were asked about rather than only by how many.
//
//  ``TrailDraftEditingTests`` owns what each operation does to the list.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

extension TrailDraftRoutingTests {
    /// Four points on one line of longitude, far enough apart that no two are
    /// the same place.
    private enum Trail {
        static let longitude: Double = 12.8317
        static let first: Double = 47.7100
        static let second: Double = 47.7120
        static let third: Double = 47.7140
        static let fourth: Double = 47.7160
        static let elsewhere: Double = 47.7300
        static let all: [Double] = [first, second, third, fourth]
    }

    private static func place(_ latitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: Trail.longitude)
    }

    private static func waypoint(_ latitude: Double) -> TrailWaypoint {
        TrailWaypoint(coordinate: place(latitude))
    }

    private static func ends(_ from: Double, _ to: Double) -> TrailLegEnds {
        TrailLegEnds(from: waypoint(from), to: waypoint(to))
    }

    /// A maker with `latitudes` drawn on it, every leg already answered.
    private static func drawn(
        _ latitudes: [Double],
        over router: any TrailLegRouting
    ) async -> TrailDraftController {
        let maker = TrailDraftController(router: router)
        maker.setEditing(true)
        for latitude in latitudes { maker.appendWaypoint(at: place(latitude)) }
        await settleDelegateHop(until: "the drawn line to settle") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        return maker
    }

    // MARK: Rearranging

    /// Legs are keyed on the two *places* they run between, so moving a row
    /// that leaves an adjacency intact leaves that leg alone.
    @Test("a reorder re-resolves only the legs whose ends changed")
    func reorderAsksOnlyForWhatMoved() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn(Trail.all, over: router)
        #expect(await router.askedCount() == 3)

        // A, B, C, D → A, D, B, C. Only B→C survives.
        maker.arrangeRows(maker.draft.rows(0, 3, 1, 2))

        await settleDelegateHop(until: "the two new legs to settle") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let asked = await router.askedEnds()
        #expect(asked.count == 5, "three legs drawn, two adjacencies made")
        #expect(
            Set(asked.suffix(2)) == [
                Self.ends(Trail.first, Trail.fourth),
                Self.ends(Trail.fourth, Trail.second),
            ]
        )
    }

    @Test("deleting a point asks only about the leg that replaces two")
    func deletingAsksOnce() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn(Trail.all, over: router)

        maker.removeStop(id: maker.draft.waypoints[1].id)

        await settleDelegateHop(until: "the rejoined leg to settle") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let asked = await router.askedEnds()
        #expect(asked.count == 4)
        #expect(asked.last == Self.ends(Trail.first, Trail.third))
    }

    @Test("adding a stop into a leg asks about the two it became")
    func insertingAsksTwice() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn([Trail.first, Trail.fourth], over: router)

        maker.addStop(at: Self.place(Trail.second), preferringLeg: Self.ends(Trail.first, Trail.fourth))

        await settleDelegateHop(until: "the two new legs to settle") {
            maker.draft.legs.count == 2
                && maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let asked = await router.askedEnds()
        #expect(asked.count == 3)
        #expect(
            Set(asked.suffix(2)) == [
                Self.ends(Trail.first, Trail.second),
                Self.ends(Trail.second, Trail.fourth),
            ]
        )
    }

    /// The shapes come back from the router's own answers, so a hiker who puts
    /// a deleted stop back where it was does not pay for those legs again —
    /// which on a server that has just started refusing is the difference
    /// between a line that comes back and one that comes back straight.
    @Test("putting a deleted stop back where it was reads no graph again")
    func puttingAStopBackReadsNothing() async {
        let nodes = TrailGraphNode.numbered(Trail.all.map(Self.place))
        let provider = CountingTrailGraphProvider(
            graph: TrailGraph(nodes: nodes, ways: [FixtureWay(id: 1, through: nodes.map(\.id))])
        )
        let maker = await Self.drawn(
            [Trail.first, Trail.second, Trail.third],
            over: OverpassTrailLegRouter(provider: provider)
        )
        let drawn = maker.draft.legs.map(\.coordinates)
        maker.removeStop(id: maker.draft.waypoints[1].id)
        await settleDelegateHop(until: "the rejoined leg to settle") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let beforeRestoring = await provider.fetchCount()

        maker.addStop(at: Self.place(Trail.second), preferringLeg: Self.ends(Trail.first, Trail.third))

        await Self.routeAFollowingLeg(to: Self.place(Trail.fourth), on: maker)
        #expect(maker.draft.legs.prefix(2).map(\.coordinates) == drawn)
        #expect(await provider.fetchCount() == beforeRestoring + 1, "only for the leg drawn after it")
    }

    /// A leg whose question is still out can be taken away by one edit and
    /// put back by the next — a stop moved and moved back while Overpass is
    /// slow. It comes back as a straight line, and it must come back
    /// *waiting*: the answer already on its way is only taken for a leg that
    /// is, and the reader asks about no leg that is not. Left straight, it
    /// stayed straight, with nothing on screen to say so.
    @Test("a leg taken away and put back while its question is out is still answered")
    func aLegPutBackWhileInFlightIsAnswered() async {
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = TrailDraftController(router: router)
        maker.setEditing(true)
        for latitude in [Trail.first, Trail.second, Trail.third] {
            maker.appendWaypoint(at: Self.place(latitude))
        }
        // A→B is being asked about and B→C waits for its turn.
        await router.waitUntilAsked()

        // A, B, C → A, C, B and straight back.
        maker.arrangeRows(maker.draft.rows(0, 2, 1))
        maker.arrangeRows(maker.draft.rows(0, 2, 1))
        #expect(maker.draft.legs.map(\.ends) == [
            Self.ends(Trail.first, Trail.second),
            Self.ends(Trail.second, Trail.third),
        ])
        let everyLegIsRouting = maker.draft.legs.allSatisfy(\.snap.isRouting)
        #expect(everyLegIsRouting, "both legs are waiting again")

        await router.release()
        await settleDelegateHop(until: "both legs to be answered") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        #expect(maker.draft.legs.allSatisfy { $0.snap == .snapped })
        #expect(await router.askedEnds() == maker.draft.legs.map(\.ends), "each once")
    }

    // MARK: A point under a finger

    /// The rule the untracked channel exists for, stated where it can be
    /// asserted: a drag is **one** edit however far the finger travels, and
    /// everything it costs is paid when the finger lifts.
    @Test("a drag asks nothing until it is let go")
    func draggingAsksNothingUntilItLands() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn([Trail.first, Trail.second, Trail.third], over: router)

        #expect(maker.beginDrag(ofWaypointAt: 1))
        for latitude in stride(from: Trail.second, to: Trail.elsewhere, by: 0.002) {
            maker.dragWaypoint(to: Self.place(latitude))
        }

        #expect(
            maker.draft.waypoints[1].latitude == Trail.second,
            "the list does not move until the finger lifts"
        )
        // Letting go asks about the point's two legs, through the one reader
        // and behind anything the frames asked.
        #expect(maker.endDrag())
        await settleDelegateHop(until: "the two moved legs to settle") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        #expect(await router.askedCount() == 4, "the line as it was and the drop, and nothing per frame")
    }

    @Test("letting go asks about the two legs the point is an end of")
    func droppingAsksAboutBothLegs() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn([Trail.first, Trail.second, Trail.third], over: router)

        #expect(maker.beginDrag(ofWaypointAt: 1))
        maker.dragWaypoint(to: Self.place(Trail.elsewhere))
        #expect(maker.endDrag())

        await settleDelegateHop(until: "the two moved legs to settle") {
            maker.draft.legs.allSatisfy { $0.snap == .snapped }
        }
        let asked = await router.askedEnds()
        #expect(asked.count == 4)
        #expect(
            Set(asked.suffix(2)) == [
                Self.ends(Trail.first, Trail.elsewhere),
                Self.ends(Trail.elsewhere, Trail.third),
            ]
        )
    }

    /// A press held on a pin and released without travelling is not an edit,
    /// so it costs no request and no store write.
    @Test("a drag that went nowhere is not an edit")
    func aDragThatWentNowhere() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn([Trail.first, Trail.second], over: router)

        #expect(maker.beginDrag(ofWaypointAt: 1))
        #expect(!maker.endDrag())

        #expect(maker.draft.waypoints.map(\.latitude) == [Trail.first, Trail.second])
        await Self.routeAFollowingLeg(to: Self.place(Trail.third), on: maker)
        #expect(await router.askedCount() == 2, "the line as it was and the leg after it")
    }

    @Test("a cancelled drag puts the point back and asks nothing")
    func aCancelledDrag() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn([Trail.first, Trail.second], over: router)

        #expect(maker.beginDrag(ofWaypointAt: 1))
        maker.dragWaypoint(to: Self.place(Trail.elsewhere))
        maker.cancelDrag()

        #expect(maker.draft.drag == nil)
        #expect(maker.draft.waypoints[1].latitude == Trail.second)
        await Self.routeAFollowingLeg(to: Self.place(Trail.third), on: maker)
        #expect(await router.askedCount() == 2, "the line as it was and the leg after it")
    }

    /// The screen going away takes the finger with it — a drag left held would
    /// be a pin the map is no longer drawing, waiting for a gesture that
    /// cannot end.
    @Test("closing the maker lets go of whatever was being dragged")
    func closingLetsGo() async {
        let router = StubTrailLegRouter(answering: .snapped)
        let maker = await Self.drawn([Trail.first, Trail.second], over: router)
        #expect(maker.beginDrag(ofWaypointAt: 1))

        maker.setEditing(false)

        #expect(maker.draft.drag == nil)
        #expect(maker.draft.waypoints[1].latitude == Trail.second)
    }

    @Test("nothing can be taken hold of while the maker is closed")
    func closedMakersHoldNothing() {
        let maker = TrailDraftController(router: StubTrailLegRouter(answering: .snapped))
        maker.setEditing(true)
        maker.appendWaypoint(at: Self.place(Trail.first))
        maker.setEditing(false)

        #expect(!maker.beginDrag(ofWaypointAt: 0))
    }

    // MARK: What is written down

    /// Every edit is written down as it happens, for the reason a point going
    /// down is: a hiker who takes a call mid-rearrange comes back to the trail
    /// they were rearranging rather than to the one before it.
    @Test("an edit is written down as it happens")
    func editsArePersisted() throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = TrailDraftController(
            store: store,
            router: StubTrailLegRouter(answering: .snapped)
        )
        maker.setEditing(true)
        for latitude in Trail.all { maker.appendWaypoint(at: Self.place(latitude)) }

        maker.removeStop(id: maker.draft.waypoints[0].id)

        #expect(store.load()?.waypoints.count == 3)
        #expect(store.load()?.waypoints.first?.latitude == Trail.second)
    }

    /// And a drag is written down **once**, when it lands. A store write per
    /// frame is a disk write per frame.
    @Test("a drag is written down when it lands and not before")
    func aDragIsPersistedOnce() throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = TrailDraftController(store: store, router: nil)
        maker.setEditing(true)
        maker.appendWaypoint(at: Self.place(Trail.first))
        maker.appendWaypoint(at: Self.place(Trail.second))

        #expect(maker.beginDrag(ofWaypointAt: 1))
        maker.dragWaypoint(to: Self.place(Trail.elsewhere))
        #expect(store.load()?.waypoints.last?.latitude == Trail.second)

        #expect(maker.endDrag())
        #expect(store.load()?.waypoints.last?.latitude == Trail.elsewhere)
    }
}
