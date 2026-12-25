//
//  TrailDraftChosenWayTests.swift
//  OpenHikesTests
//
//  A grey alternative, once chosen, stays chosen.
//
//  The router answers the same two stops the same way every time, so a
//  drawing reopened from its stops comes back as the router's default unless
//  something remembered that the hiker preferred the other way. These pin that
//  something across the two ways a drawing is reopened — a draft restored
//  after a relaunch, and the switch turned off and on — against a router that
//  always offers the same two ways. See ``TrailLegChoice``.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Trail draft chosen way")
struct TrailDraftChosenWayTests {
    nonisolated private enum Line {
        static let longitude: Double = 12.86
        static let south: Double = 47.6300
        static let north: Double = 47.6340
        static let middle: Double = 47.6320
        /// How far either way round a leg bows, in degrees of longitude.
        static let bow: Double = 0.002
    }

    /// Two ways between any two places, the same two every time: west of the
    /// straight line first — the router's default — and east as the
    /// alternative.
    nonisolated private struct TwoWayRouter: TrailLegRouting {
        @concurrent
        func route(_ ends: TrailLegEnds) async -> TrailLegRoute? {
            let first = TrailDraftChosenWayTests.way(along: ends, bowing: -Line.bow)
            let second = TrailDraftChosenWayTests.way(along: ends, bowing: Line.bow)
            return TrailLegRoute(
                coordinates: first.coordinates,
                distanceMeters: first.distanceMeters,
                snap: .snapped,
                alternatives: [second]
            )
        }
    }

    nonisolated private static func way(along ends: TrailLegEnds, bowing offset: Double) -> TrailLegPath {
        let middle = RouteCoordinate(
            latitude: (ends.start.latitude + ends.end.latitude) / 2,
            longitude: (ends.start.longitude + ends.end.longitude) / 2 + offset
        )
        let shape = [ends.start, middle, ends.end]
        return TrailLegPath(coordinates: shape, distanceMeters: shape.lengthMeters, travelTime: nil)
    }

    private static func coordinate(_ latitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: Line.longitude)
    }

    private static var ends: TrailLegEnds {
        TrailLegEnds(
            from: TrailWaypoint(coordinate: coordinate(Line.south)),
            to: TrailWaypoint(coordinate: coordinate(Line.north))
        )
    }

    private static var east: TrailLegPath { way(along: ends, bowing: Line.bow) }
    private static var west: TrailLegPath { way(along: ends, bowing: -Line.bow) }

    /// The two stops, south to north, with `chosen` remembered between them —
    /// a drawing as a restore hands it over, before anything is asked.
    private static func restored(choosing chosen: TrailLegPath) -> TrailDraft {
        let draft = TrailDraft()
        draft.replace(with: .drawing(
            waypoints: [Line.south, Line.north].map { TrailWaypoint(coordinate: coordinate($0)) },
            places: [],
            snapsToPaths: true,
            chosenLegs: [TrailLegChoice(chosen, between: ends)]
        ))
        return draft
    }

    /// Whether the line's one leg has settled on a way the router gave.
    private static func settled(_ maker: TrailDraftController) -> Bool {
        maker.draft.legs.count == 1 && maker.draft.legs.allSatisfy { $0.snap == .snapped }
    }

    /// A maker with the south-to-north leg drawn, answered, and its east way
    /// chosen over the router's west one.
    private static func drawnEast(store: TrailDraftStore? = nil) async throws -> TrailDraftController {
        let maker = TrailDraftController(store: store, router: TwoWayRouter())
        maker.setEditing(true)
        maker.appendWaypoint(at: coordinate(Line.south))
        maker.appendWaypoint(at: coordinate(Line.north))
        await settleDelegateHop(until: "the leg to be answered") { settled(maker) }
        try #require(maker.draft.legs.first?.coordinates == west.coordinates, "the router's own way first")

        maker.chooseRoute(0, forLegAt: 0)
        try #require(maker.draft.legs.first?.coordinates == east.coordinates)
        return maker
    }

    // MARK: Reopening

    @Test("a draft restored after a relaunch comes back on the way chosen")
    func aRestoredDraftKeepsTheChosenWay() async throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = try await Self.drawnEast(store: store)
        maker.setEditing(false)

        #expect(store.load()?.chosenLegs.map(\.coordinates) == [Self.east.coordinates], "written down on the tap")

        let relaunched = TrailDraftController(store: store, router: TwoWayRouter())
        relaunched.setEditing(true)
        await settleDelegateHop(until: "the restored leg to be answered") { Self.settled(relaunched) }

        #expect(relaunched.draft.legs.first?.coordinates == Self.east.coordinates)
    }

    @Test("turning path-following off and on again keeps the way chosen")
    func theSwitchKeepsTheChosenWay() async throws {
        let maker = try await Self.drawnEast()

        maker.setSnapsToPaths(false)
        maker.setSnapsToPaths(true)
        await settleDelegateHop(until: "the leg to be answered again") { Self.settled(maker) }

        #expect(maker.draft.legs.first?.coordinates == Self.east.coordinates)
    }

    /// The map is drawn a moment after the line changes, so a tap can name a way
    /// that has gone. The tip about that tap waits for one that was taken.
    @Test("choosing a way answers whether the leg still had it")
    func choosingSaysWhetherTheWayWasThere() async throws {
        let maker = try await Self.drawnEast()
        #expect(maker.chooseRoute(0, forLegAt: 0), "the router's own way, on offer beside the one chosen")

        maker.setSnapsToPaths(false)
        #expect(!maker.chooseRoute(0, forLegAt: 0), "a straight line has no other way")
    }

    // MARK: Laying a choice over an answer

    /// A choice the router no longer offers is still the hiker's: it is drawn,
    /// and the router's answer goes on offer beside it.
    @Test("a chosen way the router stopped offering is drawn, with the router's way offered")
    func aWayNoLongerOfferedIsKept() {
        let further = Self.way(along: Self.ends, bowing: 3 * Line.bow)
        let draft = Self.restored(choosing: further)
        let answer = TrailLegRoute(
            coordinates: Self.west.coordinates,
            distanceMeters: Self.west.distanceMeters,
            snap: .snapped
        )
        draft.beginRouting([Self.ends])
        draft.apply(answer, to: Self.ends)

        let leg = draft.legs.first
        #expect(leg?.coordinates == further.coordinates)
        #expect(leg?.alternatives.map(\.coordinates) == [Self.west.coordinates])
    }

    @Test(
        "a remembered way keeps its own access warning when the router offers a different path",
        arguments: [true, false]
    )
    func aRememberedWayKeepsItsAccessWarning(hasUncheckedAccess: Bool) throws {
        let draft = TrailDraft()
        draft.replace(with: .drawing(
            waypoints: [Line.south, Line.north].map { TrailWaypoint(coordinate: Self.coordinate($0)) },
            places: [],
            snapsToPaths: true
        ))
        let chosenSnap: TrailLegSnap = hasUncheckedAccess ? .unmapped(.endpointOffNetwork) : .snapped
        draft.beginRouting([Self.ends])
        draft.apply(
            TrailLegRoute(
                coordinates: Self.west.coordinates,
                distanceMeters: Self.west.distanceMeters,
                snap: chosenSnap,
                alternatives: [Self.east]
            ),
            to: Self.ends
        )
        draft.chooseAlternative(0, forLegAt: 0)
        try #require(draft.legs.first?.snap == chosenSnap)

        // Through JSON, as the stored draft keeps its choices.
        let saved = try JSONEncoder().encode(draft.chosenLegs)
        let reopened = TrailDraft()
        reopened.replace(with: .drawing(
            waypoints: draft.waypoints,
            places: [],
            snapsToPaths: true,
            chosenLegs: try JSONDecoder().decode([TrailLegChoice].self, from: saved)
        ))
        reopened.beginRouting([Self.ends])
        reopened.apply(
            TrailLegRoute(
                coordinates: Self.west.coordinates,
                distanceMeters: Self.west.distanceMeters,
                snap: hasUncheckedAccess ? .snapped : .unmapped(.endpointOffNetwork)
            ),
            to: Self.ends
        )

        #expect(reopened.legs.first?.coordinates == Self.east.coordinates)
        #expect(reopened.legs.first?.snap == chosenSnap, "the new answer describes a different path")
    }

    /// The other half of the same rule: the router's ways, offered beside a
    /// remembered one, keep what its answer said about them.
    @Test(
        "the router's way tapped back over a remembered one carries the router's access warning",
        arguments: [true, false]
    )
    func theRoutersWayKeepsItsAccessWarning(routerHasUncheckedAccess: Bool) throws {
        let further = Self.way(along: Self.ends, bowing: 3 * Line.bow)
        var choice = TrailLegChoice(further, between: Self.ends)
        choice.hasUncheckedAccess = !routerHasUncheckedAccess
        let routerSnap: TrailLegSnap = routerHasUncheckedAccess ? .unmapped(.endpointOffNetwork) : .snapped
        let choiceSnap: TrailLegSnap = routerHasUncheckedAccess ? .snapped : .unmapped(.endpointOffNetwork)
        let draft = TrailDraft()
        draft.replace(with: .drawing(
            waypoints: [Line.south, Line.north].map { TrailWaypoint(coordinate: Self.coordinate($0)) },
            places: [],
            snapsToPaths: true,
            chosenLegs: [choice]
        ))
        draft.beginRouting([Self.ends])
        draft.apply(
            TrailLegRoute(
                coordinates: Self.west.coordinates,
                distanceMeters: Self.west.distanceMeters,
                snap: routerSnap,
                alternatives: [Self.east]
            ),
            to: Self.ends
        )
        try #require(draft.legs.first?.coordinates == further.coordinates)
        try #require(draft.legs.first?.snap == choiceSnap)

        draft.chooseAlternative(0, forLegAt: 0)
        #expect(draft.legs.first?.coordinates == Self.west.coordinates)
        #expect(draft.legs.first?.snap == routerSnap, "what the router said about its own way")
        #expect(draft.chosenLegs.first?.hasUncheckedAccess == routerHasUncheckedAccess, "and what is written down")

        let other = try #require(draft.legs.first?.alternatives.firstIndex { $0.coordinates == Self.east.coordinates })
        draft.chooseAlternative(other, forLegAt: 0)
        #expect(draft.legs.first?.snap == routerSnap, "the answer's other way shares it")

        let back = try #require(draft.legs.first?.alternatives.firstIndex { $0.coordinates == further.coordinates })
        draft.chooseAlternative(back, forLegAt: 0)
        #expect(draft.legs.first?.snap == choiceSnap, "and the remembered way has its own back")
    }

    /// A refusal says the leg could not be asked about; the choice is not an
    /// answer to that, and waits for the next one. The line stays on the way
    /// chosen meanwhile: it is the line Save keeps, and the router said
    /// nothing against it.
    @Test("a refusal is said on the way chosen, and the choice waits for the next answer")
    func aRefusalKeepsTheChosenWay() {
        let draft = Self.restored(choosing: Self.east)
        #expect(draft.legs.first?.coordinates == Self.east.coordinates, "restored along the way chosen")
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false) == [Self.ends], "and still asked about")

        draft.beginRouting([Self.ends])
        draft.apply(.straight(along: Self.ends, .refused(.busy)), to: Self.ends)

        #expect(draft.legs.first?.snap == .refused(.busy))
        #expect(draft.legs.first?.coordinates == Self.east.coordinates)
        #expect(draft.legs.first?.distanceMeters == Self.east.distanceMeters)
        #expect(draft.chosenLegs.map(\.coordinates) == [Self.east.coordinates])
    }

    @Test("a chosen way with no mapped path beside it stays drawn while it is asked about again")
    func aReopenedLegStaysOnTheChosenWay() {
        let draft = Self.restored(choosing: Self.east)
        draft.beginRouting([Self.ends])
        draft.apply(.straight(along: Self.ends, .unmapped(.noPathBetween)), to: Self.ends)
        #expect(draft.legsWithNoPath == [Self.ends])

        draft.reopen([Self.ends])
        #expect(draft.legs.map(\.coordinates) == [Self.east.coordinates])
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false) == [Self.ends])

        draft.beginRouting([Self.ends])
        draft.apply(
            TrailLegRoute(
                coordinates: Self.west.coordinates,
                distanceMeters: Self.west.distanceMeters,
                snap: .snapped
            ),
            to: Self.ends
        )
        #expect(draft.legs.map(\.snap) == [.snapped])
        #expect(draft.legs.map(\.coordinates) == [Self.east.coordinates])
        #expect(draft.legs.first?.alternatives.map(\.coordinates) == [Self.west.coordinates])
    }

    /// The missing path is about the straight line, and the access about the
    /// way that is drawn.
    @Test("a chosen way whose access is unchecked keeps saying so where the router finds no path")
    func noPathKeepsTheAccessWarning() {
        var choice = TrailLegChoice(Self.east, between: Self.ends)
        choice.hasUncheckedAccess = true
        let draft = TrailDraft()
        draft.replace(with: .drawing(
            waypoints: [Line.south, Line.north].map { TrailWaypoint(coordinate: Self.coordinate($0)) },
            places: [],
            snapsToPaths: true,
            chosenLegs: [choice]
        ))
        draft.beginRouting([Self.ends])
        draft.apply(.straight(along: Self.ends, .unmapped(.noPathBetween)), to: Self.ends)

        #expect(draft.legs.map(\.snap) == [.unmapped(.endpointOffNetwork)])
        #expect(draft.legs.map(\.coordinates) == [Self.east.coordinates])
        #expect(draft.chosenLegs.map(\.hasUncheckedAccess) == [true])
    }

    @Test("a new travel mode forgets the ways chosen for the old one")
    func aNewModeForgetsTheChoice() {
        let draft = Self.restored(choosing: Self.east)
        draft.setTravelMode(.walking)
        #expect(draft.chosenLegs.isEmpty)
    }

    /// Only the legs the line has are written down: a choice for a leg a
    /// stop has since been put into is about two places no longer adjacent.
    @Test("only the legs the line still has carry their choice to disk")
    func onlyCurrentLegsAreWritten() {
        let draft = Self.restored(choosing: Self.east)
        draft.append(Self.coordinate(Line.middle))
        #expect(draft.chosenLegs.count == 1, "south to north is still a leg")

        draft.remove(atOffsets: IndexSet([1]))
        #expect(draft.chosenLegs.isEmpty)
    }
}
