//
//  TrailDraftElevationTests.swift
//  OpenHikesTests
//
//  What the trail being drawn climbs, and how often it asks to find out. A
//  question reads the squares the line crosses and takes the climb off the
//  screen until it is answered, so a run of changes has to ask once, and an
//  edit that moves no line nothing.
//
//  The quiet period is measured on a clock the suite moves by hand.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

@MainActor
@Suite("Trail draft elevation", .timeLimit(.minutes(1)))
struct TrailDraftElevationTests {
    /// Counts what it was asked. A `Mutex` rather than an actor: the call
    /// arrives off the main actor, and an actor would make every read below a
    /// suspension point.
    nonisolated final class StubHeightSource: CuratedElevationSourcing, @unchecked Sendable {
        private struct State {
            var askedCounts: [Int] = []
            var heights: [Double] = []
            var refuses = false
        }

        private let state: Mutex<State>

        /// - Parameter heights: the answer. An empty one refuses, as no signal,
        ///   no elevation archive and ground with no heights all do.
        init(heights: [Double]) {
            state = Mutex(State(heights: heights, refuses: heights.isEmpty))
        }

        /// How many points each request asked about, in order.
        var askedCounts: [Int] { state.withLock(\.askedCounts) }

        @concurrent
        func heights(at coordinates: [CLLocationCoordinate2D]) async throws -> [Double] {
            try state.withLock { current in
                current.askedCounts.append(coordinates.count)
                guard !current.refuses else {
                    throw CuratedElevationFailure.unreachable
                }
                // Cycled to the length that was asked about, because the
                // source refuses an answer of the wrong length.
                let heights = current.heights
                return (0..<coordinates.count).map { index in heights[index % heights.count] }
            }
        }
    }

    enum Line {
        static let longitude: Double = 12.86
        static let first: Double = 47.6300
        static let second: Double = 47.6320
        static let third: Double = 47.6340
        static let fourth: Double = 47.6360
        static let fifth: Double = 47.6380
        static let all: [Double] = [first, second, third, fourth]

        static func at(_ latitude: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    /// Every reversal is far past ``ElevationAccumulator``'s three-meter
    /// deadband, so the figures are plain arithmetic.
    enum Heights {
        static let trailhead: Double = 600
        static let shoulder: Double = 700
        static let dip: Double = 650
        static let summit: Double = 900
        static let all: [Double] = [trailhead, shoulder, dip, summit]
        static let climbed: Double = 350
        static let dropped: Double = 50
    }

    /// Written out rather than read off the type, so that a change to it is a
    /// change to this suite too.
    static let quietPeriod: Duration = .seconds(2)

    let clock = CommunitySearchClock()

    static func draft(_ latitudes: [Double] = Line.all) -> TrailDraft {
        let draft = TrailDraft()
        for latitude in latitudes { draft.append(Line.at(latitude)) }
        return draft
    }

    func elevationHolder(
        of draft: TrailDraft,
        source: (any CuratedElevationSourcing)?
    ) -> TrailDraftElevation {
        TrailDraftElevation(draft: draft, source: source, clock: clock)
    }

    private func editingMaker(asking source: StubHeightSource) -> TrailDraftController {
        let maker = TrailDraftController(elevationSource: source, elevationClock: clock)
        maker.setEditing(true)
        return maker
    }

    /// Until `source` has answered `questions` questions and the spinner is
    /// down.
    private func measured(
        _ elevation: TrailDraftElevation,
        by source: StubHeightSource,
        questions: Int = 1
    ) async {
        await settleTrailDraft(on: clock, until: "the drawing to be measured") {
            source.askedCounts.count == questions && !elevation.isMeasuring
        }
    }

    /// Until the newest change has come through the quiet period, which is the
    /// effect that follows a settle that asks nothing.
    private func settled(_ elevation: TrailDraftElevation) async {
        await settleTrailDraft(on: clock, until: "the newest change to settle") {
            elevation.settledRevision == elevation.revision
        }
    }

    // MARK: - What a settled drawing is told

    @Test("a settled drawing is measured once, and the figures come off the heights")
    func aSettledDrawingIsMeasured() async throws {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        await measured(elevation, by: source)

        #expect(source.askedCounts == [Line.all.count], "four points, asked about whole")
        let summary = try #require(elevation.summary)
        #expect(summary.gainMeters == Heights.climbed)
        #expect(summary.lossMeters == Heights.dropped)
        #expect(summary.highMeters == Heights.summit)
        #expect(summary.lowMeters == Heights.trailhead)
    }

    @Test("the heights are kept for the line they were read for")
    func theHeightsAreKept() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        await measured(elevation, by: source)

        let filled = elevation.samples?.interpolating(draft.routeCoordinates) ?? []
        #expect(filled.compactMap(\.elevation) == Heights.all)
    }

    @Test("heights that land colour the drawn line by steepness")
    func heightsReachTheShading() async {
        let source = StubHeightSource(heights: Heights.all)
        let maker = editingMaker(asking: source)
        for latitude in Line.all { maker.appendWaypoint(at: Line.at(latitude)) }

        await settleTrailDraft(on: clock, until: "the heights to colour the line") {
            !maker.shading.stretches(for: .elevation).isEmpty
        }

        #expect(!maker.shading.stretches(for: .elevation).isEmpty)
        #expect(maker.shading.offered.contains(.elevation))
    }

    @Test("a single point is not worth a question")
    func aSinglePointIsNotMeasured() async {
        let draft = Self.draft([Line.first])
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        await settled(elevation)

        #expect(elevation.measurement == nil, "nothing was asked")
        #expect(!elevation.isMeasuring)
        #expect(source.askedCounts.isEmpty)
        #expect(elevation.summary == nil)
    }

    // MARK: - What it costs

    @Test("a run of changes asks one question")
    func aRunOfChangesAsksOnce() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        // No turn of the main actor between them, as when a hiker draws faster
        // than the settle.
        for _ in 0..<Line.all.count { elevation.drawingDidChange() }
        await measured(elevation, by: source)

        #expect(
            source.askedCounts == [Line.all.count],
            "three of the four were superseded before they asked anything"
        )
    }

    @Test("the question waits out the quiet period on the clock it was handed")
    func theQuestionWaitsOutTheQuietPeriod() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)
        let justShort = Duration.milliseconds(1)

        elevation.drawingDidChange()
        await settleDelegateHop(until: "the change to start its quiet period") { clock.pendingWaits == 1 }
        clock.advance(by: Self.quietPeriod - justShort)

        #expect(clock.pendingWaits == 1, "still standing still")
        #expect(!elevation.isMeasuring)
        #expect(elevation.measurement == nil)

        clock.advance(by: justShort)
        await settleDelegateHop(until: "the settled drawing to be measured") {
            source.askedCounts.count == 1 && !elevation.isMeasuring
        }
        #expect(source.askedCounts == [Line.all.count])
        #expect(elevation.summary != nil)
    }

    @Test("a launch with no source never schedules anything")
    func aLaunchWithNoSourceAsksNothing() {
        let elevation = elevationHolder(of: Self.draft(), source: nil)

        #expect(!elevation.isAvailable)
        #expect(elevation.reader == nil, "nothing reads the changes")
        elevation.drawingDidChange()

        #expect(elevation.revision == 0, "and nothing was sent to be read")
        #expect(clock.pendingWaits == 0)
        #expect(!elevation.isMeasuring)
        #expect(elevation.summary == nil)
    }

    // MARK: - What a change and a refusal do

    @Test("a change to the line takes the figure away at once")
    func aChangeForgetsTheFigure() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        await measured(elevation, by: source)
        #expect(elevation.summary != nil)

        draft.append(Line.at(Line.fifth))
        elevation.drawingDidChange()

        #expect(elevation.summary == nil, "synchronously, before anything is asked")
        #expect(elevation.samples == nil)
    }

    @Test("clearing forgets the figure and the heights")
    func clearingForgetsEverything() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        await measured(elevation, by: source)
        elevation.clear()

        #expect(elevation.summary == nil)
        #expect(!elevation.isMeasuring)
        #expect(
            elevation.samples == nil,
            "and there is nothing left for a save to put on the line"
        )
    }

    /// The change still comes through the quiet period, and asks nothing.
    @Test("a change waiting when the drawing is cleared asks nothing about the next")
    func aClearedChangeAsksNothing() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        let waiting = elevation.revision
        await settleDelegateHop(until: "the change to start its quiet period") { clock.pendingWaits == 1 }
        elevation.clear()
        clock.advance(by: Self.quietPeriod)
        await settleDelegateHop(until: "the cleared change to come through") {
            elevation.settledRevision == waiting
        }

        #expect(elevation.measurement == nil, "nothing was asked about the cleared drawing")
        #expect(!elevation.isMeasuring)

        draft.append(Line.at(Line.fifth))
        elevation.drawingDidChange()
        await measured(elevation, by: source)

        #expect(source.askedCounts == [Line.all.count + 1], "one question, about the next line")
    }

    @Test("a refused answer leaves a length and no climb")
    func aRefusalLeavesNoFigure() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: [])
        let elevation = elevationHolder(of: draft, source: source)

        elevation.drawingDidChange()
        await measured(elevation, by: source)

        #expect(elevation.summary == nil)
        #expect(elevation.samples == nil)
        #expect(draft.distanceMeters > 0, "the line is still a line")
    }

    // MARK: - What the controller asks about, and what it does not

    @Test("a point going down asks about the climb")
    func aPointGoingDownAsks() async {
        let source = StubHeightSource(heights: Heights.all)
        let maker = editingMaker(asking: source)

        maker.appendWaypoint(at: Line.at(Line.first))
        maker.appendWaypoint(at: Line.at(Line.third))
        await measured(maker.elevation, by: source)

        #expect(source.askedCounts == [2])
    }

    /// The search opens prefilled with the place a stop is already at, so
    /// picking that place again is one tap.
    @Test("an edit that changes nothing asks nothing")
    func anEditThatChangesNothingAsksNothing() async throws {
        let source = StubHeightSource(heights: Heights.all)
        let maker = editingMaker(asking: source)
        maker.appendWaypoint(at: Line.at(Line.first), named: "Trailhead")
        maker.appendWaypoint(at: Line.at(Line.third))
        await measured(maker.elevation, by: source)
        let start = try #require(maker.draft.waypoints.first)
        let measuredRevision = maker.elevation.revision

        maker.placeWaypoint(start.id, at: Line.at(Line.first), named: "Trailhead")
        maker.fill(.start, at: Line.at(Line.fifth), named: "No open field")

        #expect(maker.elevation.revision == measuredRevision, "no change was sent")
        #expect(source.askedCounts == [2])
        #expect(maker.elevation.summary != nil, "the figure is still the line's")
    }

    /// A leg still waiting for its path is a straight placeholder, and Overpass
    /// is often slower than the settle.
    @Test("a line with a leg still routing is not measured until it lands")
    func aRoutingLineWaitsForItsLegs() async {
        let source = StubHeightSource(heights: Heights.all)
        let router = StubTrailLegRouter(answering: .snapped, holding: true)
        let maker = TrailDraftController(router: router, elevationSource: source, elevationClock: clock)
        maker.setEditing(true)

        maker.appendWaypoint(at: Line.at(Line.first))
        maker.appendWaypoint(at: Line.at(Line.third))
        await router.waitUntilAsked()
        await settled(maker.elevation)
        #expect(maker.elevation.measurement == nil, "nothing is asked while the leg is out")
        #expect(source.askedCounts.isEmpty)

        await router.release()
        await measured(maker.elevation, by: source)
        #expect(source.askedCounts.count == 1, "the leg landing asks once")
    }

    /// A place moves no line, which is the split
    /// ``TrailDraftController/commitLine()`` exists for.
    @Test("adding and removing places ask nothing")
    func placesAskNothing() async throws {
        let source = StubHeightSource(heights: Heights.all)
        let spring = TrailPlace(coordinate: Line.at(Line.second), name: "Spring", symbol: .water)
        let maker = TrailDraftController(
            placeSource: OnePlace(place: spring),
            elevationSource: source,
            elevationClock: clock
        )
        maker.setEditing(true)
        maker.appendWaypoint(at: Line.at(Line.first))
        maker.appendWaypoint(at: Line.at(Line.third))
        await measured(maker.elevation, by: source)
        let measuredRevision = maker.elevation.revision

        maker.finder.regionDidSettle(
            MKCoordinateRegion(
                center: Line.at(Line.second),
                latitudinalMeters: Self.searchSpanMeters,
                longitudinalMeters: Self.searchSpanMeters
            )
        )
        maker.searchNearbyPlaces()
        await settleDelegateHop(until: "the search to add its place") { !maker.draft.places.isEmpty }
        let place = try #require(maker.draft.places.first)
        maker.removePlace(id: place.id)

        #expect(maker.elevation.revision == measuredRevision, "a search and a removal, and no change sent")
        #expect(source.askedCounts == [2])
    }

    /// Small enough to be a searchable area.
    private static let searchSpanMeters: Double = 2000

    private struct OnePlace: TrailPointSourcing {
        let place: TrailPlace

        func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) -> [TrailPlace] { [place] }
    }
}
