//
//  TrailStopNamerChainTests.swift
//  OpenHikesTests
//
//  The order a stop's description is looked for in: a place beside it, then
//  Apple's address, then the path under it — and its height, whatever it is
//  called. And what is kept of the answers: a second look at the path once
//  its graph has come, and what a spot said, for a stop that moves back to
//  it.
//
//  ``TrailStopNamerTests`` next door holds the queue. This holds the chain
//  the queue runs, against a stub of the app's own map data and a geocoder
//  that only counts what it is asked: no `MKMapItem` is built, so every test
//  here runs on every release.
//

import CoreLocation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail stop namer chain")
struct TrailStopNamerChainTests {
    /// A geocoder with nothing to say, which remembers being asked.
    private final class SilentGeocoder: TrailStopNaming {
        private(set) var asked = 0

        // The protocol's shape, for a stub with nothing to wait on.
        // swiftlint:disable:next async_without_await
        func mapItem(at _: CLLocationCoordinate2D) async -> MKMapItem? {
            asked += 1
            return nil
        }
    }

    /// What reached the drawing.
    private final class Described {
        var names: [String] = []
        var heights: [Double] = []
    }

    private enum Ridge {
        static let longitude: Double = 12.86
        static let south: Double = 47.6300
        static let north: Double = 47.6340
        static let far: Double = 47.6400
    }

    private static func coordinate(_ latitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: Ridge.longitude)
    }

    private static let spot = coordinate(Ridge.south)

    /// The leg between two spots on the ridge, as the one that has just
    /// landed.
    private static func leg(_ from: Double, _ to: Double) -> TrailLegEnds {
        TrailLegEnds(
            start: RouteCoordinate(latitude: from, longitude: Ridge.longitude),
            end: RouteCoordinate(latitude: to, longitude: Ridge.longitude)
        )
    }

    private static func namer(
        _ ground: StubTrailStopGround,
        _ geocoder: SilentGeocoder? = nil
    ) -> (namer: TrailStopNamer, described: Described) {
        let namer = TrailStopNamer(source: geocoder, ground: ground)
        let described = Described()
        namer.onNamed { _, name in described.names.append(name) }
        namer.onMeasured { _, height in described.heights.append(height) }
        return (namer, described)
    }

    /// The height `measureAFollowingStop` is answered with.
    private static let followingHeight: Double = 2000

    /// Asks the height of a named stop further along, and waits for it to
    /// land.
    ///
    /// The effect a claim that *nothing was asked* waits on: the reader asks
    /// one thing at a time, oldest first, so once this answer has landed
    /// every ask queued before it has been made. Named, so it asks the ground
    /// for a height and for nothing else.
    private static func measureAFollowingStop(
        _ namer: TrailStopNamer,
        _ ground: StubTrailStopGround,
        _ described: Described
    ) async {
        ground.setHeight(followingHeight, atLatitude: Ridge.far)
        namer.nameUnnamed(in: [TrailWaypoint(coordinate: coordinate(Ridge.far), name: "Further along")])
        await settleDelegateHop(until: "the following stop's height to land") {
            described.heights.last == followingHeight
        }
    }

    // MARK: - The order

    /// A neighbour names a spot on a hillside better than an address a
    /// kilometre down the valley — and a geocoder that is never asked is a
    /// request that was never made.
    @Test("a place beside the stop names it, and Apple is not asked")
    func aPlaceComesFirst() async {
        let geocoder = SilentGeocoder()
        let ground = StubTrailStopGround(place: "Kührointhütte", trail: .named("Rinnkendlsteig"))
        let (namer, described) = Self.namer(ground, geocoder)

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot)])

        await settleDelegateHop(until: "the stop to be named") { !described.names.isEmpty }
        #expect(described.names == ["Kührointhütte"])
        #expect(geocoder.asked == 0)
    }

    @Test("with no place beside it, Apple is asked before the path names it")
    func thePathComesLast() async {
        let geocoder = SilentGeocoder()
        let (namer, described) = Self.namer(StubTrailStopGround(trail: .named("Rinnkendlsteig")), geocoder)

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot)])

        await settleDelegateHop(until: "the stop to be named") { !described.names.isEmpty }
        #expect(described.names == ["Rinnkendlsteig"])
        #expect(geocoder.asked == 1)
    }

    // MARK: - The height

    @Test("a stop nothing can name is still told its height")
    func theHeightIsAlwaysAsked() async {
        let (namer, described) = Self.namer(StubTrailStopGround(height: 1420))

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot)])

        await settleDelegateHop(until: "the height to land") { !described.heights.isEmpty }
        #expect(described.heights == [1420])
        #expect(described.names.isEmpty)
    }

    /// A stop picked out of the search arrives named, and its row still wants
    /// the height under the name.
    @Test("a stop that has a name is asked only how high it stands")
    func aNamedStopIsOnlyMeasured() async {
        let geocoder = SilentGeocoder()
        let ground = StubTrailStopGround(place: "Kührointhütte", height: 1420)
        let (namer, described) = Self.namer(ground, geocoder)

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot, name: "Kühroint")])

        await settleDelegateHop(until: "the height to land") { !described.heights.isEmpty }
        #expect(described.names.isEmpty, "the name it has is the hiker's choice")
        #expect(geocoder.asked == 0)
    }

    @Test("a stop whose height is known is not asked about again")
    func aMeasuredStopIsSettled() async {
        let ground = StubTrailStopGround(height: 1420)
        let (namer, described) = Self.namer(ground)
        let stop = TrailWaypoint(coordinate: Self.spot, name: "Kühroint", heightMeters: 1420)

        namer.nameUnnamed(in: [stop])

        await Self.measureAFollowingStop(namer, ground, described)
        #expect(described.heights == [Self.followingHeight], "only the stop after it")
        #expect(ground.heightAsks == 1)
    }

    /// A stop that moves loses its height, because the height was of where it
    /// stood. Moved back — the same search result picked again — it stands on
    /// a spot that has already been asked about and will not be asked again,
    /// so what the spot answered has to be kept and handed over. Without that
    /// the row stayed without a height until the maker was closed and opened.
    @Test("a stop moved back to a spot is told again what that spot answered, without asking")
    func aSpotsAnswerIsKept() async {
        let ground = StubTrailStopGround()
        ground.setHeight(1420, atLatitude: Ridge.south)
        ground.setHeight(604, atLatitude: Ridge.north)
        let (namer, described) = Self.namer(ground)
        let id = UUID()
        func stop(_ latitude: Double) -> TrailWaypoint {
            TrailWaypoint(coordinate: Self.coordinate(latitude), id: id, name: "Picked")
        }
        namer.nameUnnamed(in: [stop(Ridge.south)])
        await settleDelegateHop(until: "the first spot's height") { described.heights == [1420] }
        namer.nameUnnamed(in: [stop(Ridge.north)])
        await settleDelegateHop(until: "the second spot's height") { described.heights == [1420, 604] }

        namer.nameUnnamed(in: [stop(Ridge.south)])

        #expect(described.heights == [1420, 604, 1420], "handed over in the same turn, with nothing to wait for")
        await Self.measureAFollowingStop(namer, ground, described)
        #expect(ground.heightAsks == 3, "the spot was asked about once, and the stop after it once")
    }

    @Test("a stop nothing had named is told its spot's name again too, without asking")
    func aSpotsNameIsKept() async {
        let ground = StubTrailStopGround(trail: .named("Rinnkendlsteig"), height: 1420)
        let (namer, described) = Self.namer(ground)
        let id = UUID()
        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot, id: id)])
        await settleDelegateHop(until: "the first spot's height") { described.heights.count == 1 }
        ground.setTrail(.named("Königsweg"))
        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.coordinate(Ridge.north), id: id)])
        await settleDelegateHop(until: "the second spot's height") { described.heights.count == 2 }

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot, id: id)])

        #expect(described.names == ["Rinnkendlsteig", "Königsweg", "Rinnkendlsteig"])
        #expect(described.heights == [1420, 1420, 1420])
        await Self.measureAFollowingStop(namer, ground, described)
        #expect(ground.trailAsks == 2)
    }

    // MARK: - The second look at the path

    /// The start goes down before the leg that fetches the graph under it, so
    /// the first look finds no graph. A leg landing at the stop is the second
    /// look.
    @Test("a stop whose graph had not come is asked about its path when a leg lands at it")
    func thePathIsAskedAboutAgain() async {
        let ground = StubTrailStopGround(trail: .unread)
        let (namer, described) = Self.namer(ground)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to find no graph") { ground.trailAsks == 1 }

        ground.setTrail(.named("Rinnkendlsteig"))
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))

        await settleDelegateHop(until: "the path to name the stop") { !described.names.isEmpty }
        #expect(described.names == ["Rinnkendlsteig"])

        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))
        await Self.measureAFollowingStop(namer, ground, described)
        #expect(ground.trailAsks == 2, "a graph that has answered is not asked again")
    }

    /// A route that crosses graph regions: a leg lands in one while the graph
    /// under a stop further along has still not come. That miss is not the
    /// stop's answer, and spending its one second look on it left the stop
    /// unnamed for good.
    @Test("a second look that still finds no graph keeps the stop waiting for the next")
    func aMissKeepsTheAsk() async {
        let ground = StubTrailStopGround(trail: .unread)
        let (namer, described) = Self.namer(ground)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to find no graph") { ground.trailAsks == 1 }
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))
        await settleDelegateHop(until: "the second look to find none either") { ground.trailAsks == 2 }
        #expect(described.names.isEmpty)

        ground.setTrail(.named("Rinnkendlsteig"))
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))

        await settleDelegateHop(until: "the path to name the stop") { !described.names.isEmpty }
        #expect(described.names == ["Rinnkendlsteig"])
    }

    /// The first look reads no graph, and the leg that brings one lands before
    /// that answer is back. No other leg may ever land at the stop, so this one
    /// has to count.
    @Test("a leg that lands while the first look is out has the path asked about again")
    func aLegDuringTheFirstLookCounts() async {
        let geocoder = SilentGeocoder()
        let ground = StubTrailStopGround(trail: .unread, height: 1420)
        let gate = TestGate()
        ground.holdTrail(at: gate)
        let (namer, described) = Self.namer(ground, geocoder)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to be out") { gate.isHolding }

        ground.setTrail(.named("Rinnkendlsteig"))
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))
        gate.open()

        await settleDelegateHop(until: "the path to name the stop") { !described.names.isEmpty }
        await Self.measureAFollowingStop(namer, ground, described)
        #expect(described.names == ["Rinnkendlsteig"])
        #expect(ground.trailAsks == 2)
        #expect(geocoder.asked == 1, "the second look is at the path alone")
        #expect(described.heights == [1420, Self.followingHeight])
    }

    @Test("two legs that land while a second look is out have the path asked about once more")
    func legsDuringASecondLookAreOneQuestion() async {
        let ground = StubTrailStopGround(trail: .unread, height: 1420)
        let (namer, described) = Self.namer(ground)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to end with the height") { described.heights == [1420] }
        let gate = TestGate()
        ground.holdTrail(at: gate)
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))
        await settleDelegateHop(until: "the second look to be out") { gate.isHolding }

        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.far, Ridge.south))
        gate.open()

        await Self.measureAFollowingStop(namer, ground, described)
        #expect(ground.trailAsks == 3)
    }

    @Test("a leg that lands elsewhere asks nothing of a stop it does not end at")
    func aLegElsewhereAsksNothing() async {
        let ground = StubTrailStopGround(trail: .unread)
        let (namer, described) = Self.namer(ground)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to find no graph") { ground.trailAsks == 1 }

        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.north, Ridge.far))

        await Self.measureAFollowingStop(namer, ground, described)
        #expect(ground.trailAsks == 1)
    }

    /// *No named way runs here* is the graph's answer, and final: asking it
    /// again on every leg would be a read to be told the same thing.
    @Test("a graph that was read and named nothing is not asked again")
    func aReadGraphIsFinal() async {
        let ground = StubTrailStopGround(trail: .unnamed)
        let (namer, described) = Self.namer(ground)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to read the graph") { ground.trailAsks == 1 }

        ground.setTrail(.named("Rinnkendlsteig"))
        namer.lookAgainForTrails(in: stops, at: Self.leg(Ridge.south, Ridge.north))

        await Self.measureAFollowingStop(namer, ground, described)
        #expect(ground.trailAsks == 1)
        #expect(described.names.isEmpty)
    }

    // MARK: - Closing

    /// The reader holds the namer while a question is out, so a namer that is
    /// gone is a reader that has ended.
    @Test("an answer that comes after the maker closed is dropped, and ends the reader")
    func anAnswerAfterClosingIsDropped() async {
        let ground = StubTrailStopGround(trail: .named("Rinnkendlsteig"), height: 1420)
        let gate = TestGate()
        ground.holdTrail(at: gate)
        weak var closed: TrailStopNamer?
        let answers: Described
        do {
            let (namer, described) = Self.namer(ground)
            closed = namer
            answers = described
            namer.nameUnnamed(in: [Ridge.south, Ridge.north].map { TrailWaypoint(coordinate: Self.coordinate($0)) })
            await settleDelegateHop(until: "the first stop's question to be out") { gate.isHolding }
            namer.clear()
        }

        gate.open()

        await settleDelegateHop(until: "the reader to have ended") { closed == nil }
        #expect(answers.names.isEmpty)
        #expect(answers.heights.isEmpty)
        #expect(ground.trailAsks == 1, "the second stop was given up with the first")
    }
}
