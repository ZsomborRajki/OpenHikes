//
//  TrailDraftElevationTests.swift
//  OpenHikesTests
//
//  What the trail being drawn climbs, and how often it asks to find out.
//
//  Two things are asserted here. The first is ordinary: a settled drawing is
//  measured, the figures come off the sampled heights, and a refusal leaves a
//  length and no climb — the same degradation a curated route already has.
//
//  The second is **how often anything is asked at all**. A question reads the
//  squares the line crosses, from the tile server where the device holds none
//  yet, and a change that asks one takes the climb off the screen until it is
//  answered. And the drawing changes under the question: a tap adds a point,
//  a leg that snaps reshapes the line without the hiker touching anything,
//  and marking a spring changes no geometry whatsoever. So a run of changes
//  has to ask once, not once a tap, and an edit that moves no line has to ask
//  nothing rather than take a figure that is still right off the screen.
//
//  The quiet period is measured on a clock the suite holds, handed in through
//  ``TrailDraftElevation``'s `clock` seam and moved on by hand, for the reason
//  the repository instructions give under *Deliberate test seams*. Waiting two
//  real seconds per assertion would make this the slowest file in the bundle,
//  to measure nothing the clock does not already expose.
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
    /// A source that answers heights without a network, and counts what it was
    /// asked.
    ///
    /// `final class` behind a `Mutex` rather than an actor, for the reason
    /// ``CuratedElevationTests``' own stub is one: the call arrives off the
    /// main actor and an actor would turn every read below into a suspension
    /// point.
    nonisolated private final class StubHeightSource: CuratedElevationSourcing, @unchecked Sendable {
        private struct State {
            var askedCounts: [Int] = []
            var heights: [Double] = []
            var refuses = false
        }

        private let state: Mutex<State>

        /// - Parameter heights: the answer. An empty one refuses, which is the
        ///   shape no signal, a launch with no elevation archive and ground
        ///   with no heights all arrive in.
        init(heights: [Double]) {
            state = Mutex(State(heights: heights, refuses: heights.isEmpty))
        }

        /// How many points each request asked about, in order. The *count* of
        /// this array is the interesting half: it says whether a run of edits
        /// was folded into one question.
        var askedCounts: [Int] { state.withLock(\.askedCounts) }

        @concurrent
        func heights(at coordinates: [CLLocationCoordinate2D]) async throws -> [Double] {
            try state.withLock { current in
                current.askedCounts.append(coordinates.count)
                guard !current.refuses else {
                    throw CuratedElevationFailure.unreachable
                }
                // Cycled to the length that was asked about, because the
                // source refuses an answer of the wrong length and every case
                // below is about something else.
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

    /// A climb, a dip and a summit, and what they add up to.
    ///
    /// Every reversal here is far past ``ElevationAccumulator``'s three-metre
    /// deadband, so the figures are plain arithmetic: up a hundred, down
    /// fifty, up two hundred and fifty.
    enum Heights {
        static let trailhead: Double = 600
        static let shoulder: Double = 700
        static let dip: Double = 650
        static let summit: Double = 900
        static let all: [Double] = [trailhead, shoulder, dip, summit]
        static let climbed: Double = 350
        static let dropped: Double = 50
    }

    /// The quiet period, written out rather than read off the type, so that a
    /// change to it is a change to this suite too.
    static let quietPeriod: Duration = .seconds(2)

    /// What every elevation and maker here measures its quiet period on.
    let clock = CommunitySearchClock()

    static func draft(_ latitudes: [Double] = Line.all) -> TrailDraft {
        let draft = TrailDraft()
        for latitude in latitudes { draft.append(Line.at(latitude)) }
        return draft
    }

    /// An elevation holder whose quiet period is measured on ``clock``, so a
    /// case can move it on by hand.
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

    /// Lets the drawing settle until `source` has answered `questions`
    /// questions and the spinner is down.
    private func measured(
        _ elevation: TrailDraftElevation,
        by source: StubHeightSource,
        questions: Int = 1
    ) async {
        await settleTrailDraft(on: clock, until: "the drawing to be measured") {
            source.askedCounts.count == questions && !elevation.isMeasuring
        }
    }

    /// Lets the drawing settle until the newest change has come through the
    /// quiet period — the effect that follows a settle which asks nothing.
    private func settled(_ elevation: TrailDraftElevation) async {
        await settleTrailDraft(on: clock, until: "the newest change to settle") {
            elevation.settledRevision == elevation.revision
        }
    }

    // MARK: - What a settled drawing is told

    /// The ordinary case: a drawing settles, one question is asked about the
    /// line's own points, and the climb and the descent come back off it.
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

    /// And the heights themselves are kept, on the points they were read at,
    /// so a save can put them on the line.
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

    /// The same heights colour the line by steepness in the maker, which is
    /// the controller handing them on — see ``TrailDraftShading``.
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

    /// A line with one point on it is a place rather than a trail and has no
    /// climb to ask about — the same floor ``TrailDraftSave`` refuses below.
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

    /// **The whole point of the debounce.** A hiker putting four points down
    /// asks one question, not four — and the one that is asked is about the
    /// line as it finally stood.
    @Test("a run of changes asks one question")
    func aRunOfChangesAsksOnce() async {
        let draft = Self.draft()
        let source = StubHeightSource(heights: Heights.all)
        let elevation = elevationHolder(of: draft, source: source)

        // Four changes with no turn of the main actor between them, which is
        // what a hiker tapping faster than the settle looks like.
        for _ in 0..<Line.all.count { elevation.drawingDidChange() }
        await measured(elevation, by: source)

        #expect(
            source.askedCounts == [Line.all.count],
            "three of the four were superseded before they asked anything"
        )
    }

    /// Two seconds of standing still, on the clock the holder was handed, and
    /// not a moment less.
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

    /// A launch with no source asks nothing at all and says so, rather than
    /// asking and failing — the shape ``TrailPointFinder/isAvailable`` and
    /// ``TrailDraftController/canSnapToPaths`` both take.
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

    /// The figure goes the instant the line does, rather than sitting beside a
    /// length that describes a different trail.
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

    /// Closing the maker forgets everything, so a figure never outlives the
    /// screen it was drawn on.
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

    /// A drawing saved or discarded while its last change was waiting out
    /// the quiet period: that change still comes through, and asks nothing.
    /// The next drawing is asked about once, for its own line.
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

    /// A refusal is a length and no climb, which is what a curated route with
    /// no heights already looks like. Nothing is drawn as broken.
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

    /// A point going down moves the line, so the climb is asked about again.
    @Test("a point going down asks about the climb")
    func aPointGoingDownAsks() async {
        let source = StubHeightSource(heights: Heights.all)
        let maker = editingMaker(asking: source)

        maker.appendWaypoint(at: Line.at(Line.first))
        maker.appendWaypoint(at: Line.at(Line.third))
        await measured(maker.elevation, by: source)

        #expect(source.askedCounts == [2])
    }

    /// An edit that changes nothing is not an edit. Picking the place a stop
    /// is already at — the search opens prefilled with it — used to throw the
    /// figure away and pay for the same number again.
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

    /// A leg still waiting for its path is a straight placeholder, and
    /// measuring it reads the squares for a line that is about to change.
    /// Overpass is often slower than the settle, so a long route used to ask
    /// one of these per gap between two legs.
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

    /// **Adding places asks nothing**, and that is the split
    /// ``TrailDraftController/commitLine()`` exists for: a place is a spot
    /// beside the trail, the line is the number it already was, and a search
    /// adding forty springs would otherwise ask again to be told so.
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
