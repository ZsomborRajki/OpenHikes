//
//  TrailStopStepTests.swift
//  OpenHikesTests
//
//  VoiceOver's *Move Up* and *Move Down*: the drag, one row at a time.
//
//  Every order here is written out rather than worked out, so that nothing in
//  the app is held to itself.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail stop steps")
struct TrailStopStepTests {
    /// A route, and what each of its stops comes to, moved up and moved down.
    /// `nil` where there is no row to move past.
    struct Route: Sendable, CustomTestStringConvertible {
        let stops: String
        let up: [String?]
        let down: [String?]

        var testDescription: String { stops }
    }

    nonisolated static let routes = [
        Route(stops: "AB", up: [nil, "BA"], down: ["BA", nil]),
        Route(stops: "ABC", up: [nil, "BAC", "ACB"], down: ["BAC", "ACB", nil]),
        Route(
            stops: "ABCD",
            up: [nil, "BACD", "ACBD", "ABDC"],
            down: ["BACD", "ACBD", "ABDC", nil]
        ),
        Route(
            stops: "ABCDE",
            up: [nil, "BACDE", "ACBDE", "ABDCE", "ABCED"],
            down: ["BACDE", "ACBDE", "ABDCE", "ABCED", nil]
        ),
        Route(
            stops: "ABCDEF",
            up: [nil, "BACDEF", "ACBDEF", "ABDCEF", "ABCEDF", "ABCDFE"],
            down: ["BACDEF", "ACBDEF", "ABDCEF", "ABCEDF", "ABCDFE", nil]
        ),
    ]

    private static let south: Double = 47.6300
    private static let spacing: Double = 0.001

    private static func coordinate(_ step: Int) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: south + Double(step) * spacing, longitude: 12.86)
    }

    /// A maker with one stop for each letter of `names`, in that order.
    private static func maker(_ names: String, store: TrailDraftStore? = nil) -> TrailDraftController {
        let maker = TrailDraftController(store: store)
        maker.setEditing(true)
        for (index, name) in names.enumerated() {
            maker.appendWaypoint(at: coordinate(index), named: String(name))
        }
        return maker
    }

    /// Steps the stop at `index`, as the maker's screen does, and answers
    /// whether there was a row to move past.
    private static func step(_ index: Int, _ step: TrailStopStep, in maker: TrailDraftController) -> Bool {
        let rows = maker.draft.slots.map(\.id)
        let id = maker.draft.waypoints[index].id.uuidString
        guard let drop = TrailStopSlot.drop(in: rows, stepping: id, step) else { return false }
        maker.arrangeRows(TrailStopSlot.rearranged(rows, moving: drop.sources, before: drop.before))
        return true
    }

    private static func names(_ maker: TrailDraftController) -> String {
        maker.draft.waypoints.map(\.name).joined()
    }

    @Test("every stop moves one place, and the two ends have nowhere to go", arguments: routes)
    func everyStopMovesOnePlace(_ route: Route) {
        for index in 0..<route.stops.count {
            for (step, expected) in [(TrailStopStep.up, route.up[index]), (.down, route.down[index])] {
                let maker = Self.maker(route.stops)

                let moved = Self.step(index, step, in: maker)

                #expect(moved == (expected != nil), "stop \(index + 1) \(step)")
                #expect(Self.names(maker) == expected ?? route.stops, "stop \(index + 1) \(step)")
            }
        }
    }

    /// The open field is a row to move past, so a hiker who cannot see the
    /// drag can still say that the one stop is where the route ends.
    @Test("a lone stop moves down to be the destination, and up to be the start again")
    func aLoneStopChangesEnds() throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let maker = Self.maker("A", store: store)
        let id = maker.draft.waypoints[0].id
        try #require(maker.draft.slots == [.point(index: 0, id: id), .open(.end)])
        #expect(!Self.step(0, .up, in: maker), "the start is already the first row")

        #expect(Self.step(0, .down, in: maker))

        #expect(maker.draft.slots == [.open(.start), .point(index: 0, id: id)])
        #expect(maker.draft.role(ofWaypointAt: 0) == .end)
        #expect(store.load()?.startIsOpen == true, "written down with the drawing")
        #expect(!Self.step(0, .down, in: maker), "the destination is already the last row")

        #expect(Self.step(0, .up, in: maker))

        #expect(maker.draft.slots == [.point(index: 0, id: id), .open(.end)])
        #expect(maker.draft.role(ofWaypointAt: 0) == .start)
        #expect(store.load()?.startIsOpen == false)
    }

    @Test("a loop stays closed while its stops are stepped, back to whichever is first")
    func aLoopStaysClosed() throws {
        let maker = Self.maker("ABC")
        maker.setReturnsToStart(true)
        #expect(!Self.step(2, .down, in: maker), "the way back is no row to move past")

        #expect(Self.step(0, .down, in: maker))

        #expect(Self.names(maker) == "BAC")
        #expect(maker.draft.returnsToStart)
        let back = try #require(maker.draft.returnLeg)
        #expect(back.ends == TrailLegEnds(from: maker.draft.waypoints[2], to: maker.draft.waypoints[0]))
    }

    @Test("a row that is not in the list goes nowhere")
    func aRowThatIsGone() {
        #expect(TrailStopSlot.drop(in: ["a", "b"], stepping: "c", .up) == nil)
        #expect(TrailStopSlot.drop(in: ["a", "b"], stepping: "c", .down) == nil)
    }
}
