//
//  TrailDraftHeldLineEditTests.swift
//  OpenHikesTests
//
//  The route edited beside a drawn line whose paths are still being found.
//  The edit stands: the line stays as it is, and its legs go to the router.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

// Made-up coordinates, as in `TrailStrokeGround`.
// swiftlint:disable no_magic_numbers

/// The spots every route here is made of.
nonisolated enum HeldLineSpot {
    case bend, farm, ford, hut, lake, peak, pond, start

    @MainActor var coordinate: CLLocationCoordinate2D {
        switch self {
        case .start: TrailStrokeGround.onRidge(47.7000)
        case .ford: TrailStrokeGround.onRidge(47.7020)
        case .hut: TrailStrokeGround.onRidge(47.7050)
        case .farm: TrailStrokeGround.onRidge(47.7050, eastMeters: 200)
        case .bend: TrailStrokeGround.onRidge(47.7050, eastMeters: 400)
        case .pond: TrailStrokeGround.onRidge(47.7075)
        case .peak: TrailStrokeGround.onRidge(47.7100)
        case .lake: TrailStrokeGround.onRidge(47.7150)
        }
    }
}

// swiftlint:enable no_magic_numbers

/// One route, the line drawn on it, the edit made while the line waits, and
/// the stops that should be there afterwards.
nonisolated struct HeldLineEdit: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let stops: [HeldLineSpot]
    let line: [HeldLineSpot]
    let expected: [HeldLineSpot]
    /// Whether the route is a loop once the line is on it, and stays one.
    var isLoop = false
    let change: @MainActor @Sendable (TrailDraft) -> Void

    init(
        _ name: String,
        on stops: [HeldLineSpot],
        line: [HeldLineSpot],
        leaves expected: [HeldLineSpot],
        change: @escaping @MainActor @Sendable (TrailDraft) -> Void
    ) {
        testDescription = name
        self.stops = stops
        self.line = line
        self.expected = expected
        self.change = change
    }

    /// Whether the line ends at the route's one stop.
    var arrivesAtItsStop: Bool {
        stops.count == 1 && line.last == stops.first
    }

    func onALoop() -> Self {
        var edit = self
        edit.isLoop = true
        return edit
    }
}

nonisolated extension HeldLineEdit {
    /// Edits to a route that stays open. A lone stop is the destination, with
    /// its start still open, where the line does not end at it.
    static let openRoutes: [Self] = [
        Self(
            "stop added after the only one",
            on: [.hut],
            line: [.start, .hut],
            leaves: [.start, .hut, .peak]
        ) { $0.append(HeldLineSpot.peak.coordinate) },
        Self(
            "stop added after the destination",
            on: [.hut],
            line: [.start, .ford],
            leaves: [.start, .ford, .hut, .peak]
        ) { $0.append(HeldLineSpot.peak.coordinate) },
        Self(
            "the line's first stop removed",
            on: [.start, .hut],
            line: [.hut, .peak],
            leaves: [.start, .peak]
        ) { $0.remove(atOffsets: [1]) },
        Self(
            "the line's first stop dragged",
            on: [.start, .hut],
            line: [.hut, .peak],
            leaves: [.start, .farm, .peak]
        ) { $0.move(waypointAt: 1, to: HeldLineSpot.farm.coordinate) },
        Self(
            "stop put into the line",
            on: [.start, .hut],
            line: [.hut, .peak],
            leaves: [.start, .hut, .pond, .peak]
        ) { $0.insert(HeldLineSpot.pond.coordinate, intoLegAt: 1) },
    ]

    /// Edits to a loop, which either the line closed or it redrew the way back
    /// of.
    static let loops: [Self] = [
        Self(
            "stop added",
            on: [.start, .peak, .hut],
            line: [.hut, .bend, .start],
            leaves: [.start, .peak, .hut, .lake]
        ) { $0.append(HeldLineSpot.lake.coordinate) },
        Self(
            "first two stops swapped",
            on: [.start, .hut, .peak],
            line: [.peak, .bend, .start],
            leaves: [.hut, .start, .peak]
        ) { $0.arrangeRows($0.rows(1, 0, 2)) },
        // The line's own leg is then in the loop still, and not its way back.
        Self(
            "begun one stop on",
            on: [.start, .hut, .peak],
            line: [.peak, .bend, .start],
            leaves: [.hut, .peak, .start]
        ) { $0.arrangeRows($0.rows(1, 2, 0)) },
        Self(
            "start removed",
            on: [.start, .hut, .peak, .lake],
            line: [.lake, .bend, .start],
            leaves: [.hut, .peak, .lake]
        ) { $0.remove(atOffsets: [0]) },
        Self(
            "start dragged",
            on: [.start, .hut, .peak],
            line: [.peak, .bend, .start],
            leaves: [.ford, .hut, .peak]
        ) { $0.move(waypointAt: 0, to: HeldLineSpot.ford.coordinate) },
        Self(
            "last stop dragged",
            on: [.start, .hut, .peak],
            line: [.peak, .bend, .start],
            leaves: [.start, .hut, .lake]
        ) { $0.move(waypointAt: 2, to: HeldLineSpot.lake.coordinate) },
    ].map { $0.onALoop() }
}

@MainActor
@Suite("Trail draft held line edit")
struct TrailDraftHeldLineEditTests {
    private typealias Ground = TrailStrokeGround

    private static func stroke(_ spots: [HeldLineSpot]) -> TrailStroke {
        Ground.stroke(through: spots.map(\.coordinate))
    }

    /// `stroke` as a tracer finds it over a path a little off the finger.
    private static func onPath(_ stroke: TrailStroke) -> TrailTrace {
        let shifted = stroke.coordinates.map { spot in
            RouteCoordinate(Ground.onRidge(spot.latitude, eastMeters: 8))
        }
        return TrailTrace(pieces: [TrailTracePiece(coordinates: shifted, isMatched: true)])
    }

    private static func coordinates(of spots: [HeldLineSpot]) -> [RouteCoordinate] {
        spots.map { RouteCoordinate($0.coordinate) }
    }

    private static func coordinates(_ draft: TrailDraft) -> [RouteCoordinate] {
        draft.waypoints.map(\.routeCoordinate)
    }

    /// `edit`'s route with its line held and the change made.
    private static func edited(_ edit: HeldLineEdit, closedFirst: Bool) -> TrailDraft {
        let draft = TrailDraft()
        if edit.stops.count == 1, !edit.arrivesAtItsStop {
            draft.fill(.end, with: edit.stops[0].coordinate)
        } else {
            for stop in edit.stops { draft.append(stop.coordinate) }
        }
        draft.setReturnsToStart(closedFirst)
        draft.hold(stroke(edit.line))
        #expect(draft.returnsToStart == edit.isLoop)
        edit.change(draft)
        return draft
    }

    /// Settles the line on its paths, and expects the edit to stand.
    private static func expectAnswerChangesNothing(_ edit: HeldLineEdit, closedFirst: Bool = false) {
        let draft = edited(edit, closedFirst: closedFirst)
        let stops = draft.waypoints
        let drawn = stroke(edit.line)

        draft.settle(drawn, as: onPath(drawn))

        #expect(coordinates(draft) == coordinates(of: edit.expected))
        #expect(draft.waypoints == stops)
        #expect(draft.returnsToStart == edit.isLoop)
        #expect(draft.heldLines.isEmpty)
        // No router has been asked yet, so each leg has to be one it will be.
        #expect(draft.legsAwaitingRoutes(retryingRefusals: false) == draft.legs.map(\.ends))
    }

    /// Gives up on the line as the maker does when it closes, its questions
    /// first and then its held lines, and expects the edit to stand.
    private static func expectClosingChangesNothing(_ edit: HeldLineEdit, closedFirst: Bool = false) {
        let draft = edited(edit, closedFirst: closedFirst)

        draft.stopRouting()
        draft.settleHeldLinesAsDrawn()

        #expect(coordinates(draft) == coordinates(of: edit.expected))
        #expect(draft.returnsToStart == edit.isLoop)
        #expect(draft.heldLines.isEmpty)
        #expect(!draft.isRouting)
    }

    @Test("an edit beside a line outlives the answer about its paths", arguments: HeldLineEdit.openRoutes)
    func editOutlivesTheAnswer(_ edit: HeldLineEdit) {
        Self.expectAnswerChangesNothing(edit)
    }

    @Test("an edit beside a line outlives the maker closing before the answer", arguments: HeldLineEdit.openRoutes)
    func editOutlivesClosing(_ edit: HeldLineEdit) {
        Self.expectClosingChangesNothing(edit)
    }

    @Test("an edit to a loop a line closed outlives the answer, and the maker closing", arguments: HeldLineEdit.loops)
    func editOutlivesTheClosingLine(_ edit: HeldLineEdit) {
        Self.expectAnswerChangesNothing(edit)
        Self.expectClosingChangesNothing(edit)
    }

    @Test("an edit to a loop whose way back was redrawn outlives both too", arguments: HeldLineEdit.loops)
    func editOutlivesTheRedrawnWayBack(_ edit: HeldLineEdit) {
        Self.expectAnswerChangesNothing(edit, closedFirst: true)
        Self.expectClosingChangesNothing(edit, closedFirst: true)
    }

    // MARK: Other lines still held

    @Test("a line drawn on from one the hiker changed still gets its paths")
    func laterLineSettlesOverAChangedOne() {
        let draft = TrailDraft()
        for stop in [HeldLineSpot.start, .hut] { draft.append(stop.coordinate) }
        let first = Self.stroke([.hut, .peak])
        let second = Self.stroke([.peak, .lake])
        draft.hold(first)
        draft.hold(second)
        draft.remove(atOffsets: [1])

        draft.settle(first, as: Self.onPath(first))
        #expect(draft.heldLines.map(\.stroke) == [second])
        draft.settle(second, as: Self.onPath(second))

        #expect(draft.waypoints.count == 3)
        #expect(Array(Self.coordinates(draft).prefix(2)) == Self.coordinates(of: [.start, .peak]))
        #expect(draft.legs.map(\.snap) == [.freehand, .snapped])
    }

    @Test("a loop closed by a line the hiker changed stays closed while the line before it settles")
    func loopOutlivesTheLineUnderIt() {
        let draft = TrailDraft()
        for stop in [HeldLineSpot.start, .hut] { draft.append(stop.coordinate) }
        let first = Self.stroke([.hut, .peak])
        let round = Self.stroke([.peak, .bend, .start])
        draft.hold(first)
        draft.hold(round)
        draft.move(waypointAt: 0, to: HeldLineSpot.ford.coordinate)

        draft.settle(first, as: Self.onPath(first))
        draft.settle(round, as: Self.onPath(round))

        #expect(draft.waypoints.count == 3)
        #expect(draft.returnsToStart)
        #expect(draft.legs.map(\.snap) == [.freehand, .snapped, .freehand])
    }

    // MARK: In the maker

    private static func maker(
        _ tracer: StubTrailStrokeTracer,
        _ router: StubTrailLegRouter,
        store: TrailDraftStore? = nil
    ) -> TrailDraftController {
        let maker = TrailDraftController(store: store, router: router, tracing: TrailDraftTracing(tracer: tracer))
        maker.setEditing(true)
        maker.tracing.isOn.toggle()
        return maker
    }

    @Test("the legs of a line left as it stands are asked of the router once each, one at a time")
    func legsOfAChangedLineAreRouted() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = Self.maker(tracer, router)
        maker.appendWaypoint(at: HeldLineSpot.hut.coordinate, named: "Hut")
        maker.trace(Self.stroke([.start, .hut]))
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }
        maker.appendWaypoint(at: HeldLineSpot.peak.coordinate, named: "Summit")
        await router.waitUntilAsked()

        tracer.release()
        await settleDelegateHop(until: "the line's paths to be found") { maker.draft.heldLines.isEmpty }
        #expect(maker.draft.legs.map(\.snap) == [.routing, .routing])
        #expect(await router.askedCount() == 1, "the drawn leg waits its turn")

        await router.release()
        await settleDelegateHop(until: "both legs to be answered") { !maker.draft.isRouting }

        #expect(maker.draft.legs.map(\.snap) == [.snapped, .snapped])
        let asked = maker.draft.legs.map(\.ends)
        #expect(await router.askedEnds() == asked.reversed())
    }

    @Test("a maker closed before the answer writes the route down in the order the hiker made")
    func closedMakerWritesTheEditedRoute() throws {
        let store = TrailDraftStore(context: try Fixture.modelContext())
        let tracer = StubTrailStrokeTracer(holding: true)
        defer { tracer.release() }
        let maker = Self.maker(tracer, StubTrailLegRouter(answering: .snapped), store: store)
        maker.appendWaypoint(at: HeldLineSpot.hut.coordinate, named: "Hut")
        maker.trace(Self.stroke([.start, .hut]))
        maker.appendWaypoint(at: HeldLineSpot.peak.coordinate, named: "Summit")

        maker.setEditing(false)

        let stored = try #require(store.load())
        #expect(stored.waypoints.map(\.routeCoordinate) == Self.coordinates(of: [.start, .hut, .peak]))
        #expect(!stored.returnsToStart)
    }

    @Test("a line that waits while Follow Paths is turned off is read again and kept to the finger")
    func pathsSwitchedOffWhileWaiting() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer, StubTrailLegRouter(answering: .snapped))
        maker.appendWaypoint(at: HeldLineSpot.start.coordinate, named: "Start")
        let drawn = Self.stroke([.start, .bend, .peak])
        maker.trace(drawn)
        await settleDelegateHop(until: "the line to be asked about") { tracer.askedCount == 1 }

        maker.setSnapsToPaths(false)
        tracer.release()
        await settleDelegateHop(until: "the line to be read again") { maker.draft.heldLines.isEmpty }

        #expect(tracer.asked.map(\.followingPaths) == [true, false])
        #expect(maker.draft.waypoints.count == 3, "the bend is a stop")
        #expect(maker.draft.waypoints.last?.routeCoordinate == RouteCoordinate(HeldLineSpot.peak.coordinate))
    }

    @Test("a line the hiker has changed is not read before the line drawn after it")
    func changedLineIsNotReadFirst() async {
        let tracer = StubTrailStrokeTracer(holding: true)
        let maker = Self.maker(tracer, StubTrailLegRouter(answering: .snapped))
        maker.appendWaypoint(at: HeldLineSpot.start.coordinate, named: "Start")
        let lines = [Self.stroke([.start, .hut]), Self.stroke([.hut, .peak]), Self.stroke([.peak, .lake])]
        for line in lines { maker.trace(line) }
        await settleDelegateHop(until: "the first line to be asked about") { tracer.askedCount == 1 }

        // Where the first line ends and the second begins.
        maker.removeStop(id: maker.draft.waypoints[1].id)
        tracer.release()
        await settleDelegateHop(until: "the last line's paths to be found") { maker.draft.heldLines.isEmpty }

        #expect(tracer.asked.map(\.stroke) == [lines[0], lines[2]])
        #expect(Self.coordinates(maker.draft) == Self.coordinates(of: [.start, .peak, .lake]))
        #expect(maker.draft.legs.last?.snap == .snapped)
    }
}
