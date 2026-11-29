//
//  TrailStopNamerChainTests.swift
//  OpenHikesTests
//
//  The order a stop's description is looked for in: a place beside it, then
//  Apple's address, then the path under it — and its height, whatever it is
//  called.
//
//  ``TrailStopNamerTests`` next door holds the queue. This holds the chain
//  the queue runs, against a stub of the app's own map data and a geocoder
//  that only counts what it is asked: no `MKMapItem` is built, so every test
//  here runs on every release.
//

import CoreLocation
import MapKit
@testable import OpenHikes
import Synchronization
import Testing

@MainActor
@Suite("Trail stop namer chain")
struct TrailStopNamerChainTests {
    /// The app's own data about a spot, as a suite says it is.
    ///
    /// Behind a lock rather than an actor, so a settle condition, which is
    /// synchronous, can read how often the path was asked about.
    nonisolated private final class Ground: TrailStopGroundReading, Sendable {
        private struct Answers {
            var place: String?
            var trail: String?
            var height: Double?
            var trailAsks = 0
        }

        private let answers: Mutex<Answers>

        init(place: String? = nil, trail: String? = nil, height: Double? = nil) {
            answers = Mutex(Answers(place: place, trail: trail, height: height))
        }

        @concurrent
        func placeName(near _: CLLocationCoordinate2D) async -> String? {
            answers.withLock(\.place)
        }

        @concurrent
        func trailName(at _: CLLocationCoordinate2D) async -> String? {
            answers.withLock { answers in
                answers.trailAsks += 1
                return answers.trail
            }
        }

        @concurrent
        func height(at _: CLLocationCoordinate2D) async -> Double? {
            answers.withLock(\.height)
        }

        var trailAsks: Int { answers.withLock(\.trailAsks) }

        /// The graph under the spot arriving, as it does when a leg lands.
        func setTrail(_ name: String?) {
            answers.withLock { $0.trail = name }
        }
    }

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

    private static let spot = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)

    private static func namer(
        _ ground: Ground,
        _ geocoder: SilentGeocoder? = nil
    ) -> (namer: TrailStopNamer, described: Described) {
        let namer = TrailStopNamer(source: geocoder, ground: ground)
        let described = Described()
        namer.onNamed { _, name in described.names.append(name) }
        namer.onMeasured { _, height in described.heights.append(height) }
        return (namer, described)
    }

    /// A neighbour names a spot on a hillside better than an address a
    /// kilometre down the valley — and a geocoder that is never asked is a
    /// request that was never made.
    @Test("a place beside the stop names it, and Apple is not asked")
    func aPlaceComesFirst() async {
        let geocoder = SilentGeocoder()
        let (namer, described) = Self.namer(Ground(place: "Kührointhütte", trail: "Rinnkendlsteig"), geocoder)

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot)])

        await settleDelegateHop(until: "the stop to be named") { !described.names.isEmpty }
        #expect(described.names == ["Kührointhütte"])
        #expect(geocoder.asked == 0)
    }

    @Test("with no place beside it, Apple is asked before the path names it")
    func thePathComesLast() async {
        let geocoder = SilentGeocoder()
        let (namer, described) = Self.namer(Ground(trail: "Rinnkendlsteig"), geocoder)

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot)])

        await settleDelegateHop(until: "the stop to be named") { !described.names.isEmpty }
        #expect(described.names == ["Rinnkendlsteig"])
        #expect(geocoder.asked == 1)
    }

    @Test("a stop nothing can name is still told its height")
    func theHeightIsAlwaysAsked() async {
        let (namer, described) = Self.namer(Ground(height: 1420))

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
        let ground = Ground(place: "Kührointhütte", height: 1420)
        let (namer, described) = Self.namer(ground, geocoder)

        namer.nameUnnamed(in: [TrailWaypoint(coordinate: Self.spot, name: "Kühroint")])

        await settleDelegateHop(until: "the height to land") { !described.heights.isEmpty }
        #expect(described.names.isEmpty, "the name it has is the hiker's choice")
        #expect(geocoder.asked == 0)
    }

    @Test("a stop whose height is known is not asked about again")
    func aMeasuredStopIsSettled() async {
        let ground = Ground(height: 1420)
        let (namer, described) = Self.namer(ground)
        let stop = TrailWaypoint(coordinate: Self.spot, name: "Kühroint", heightMeters: 1420)

        namer.nameUnnamed(in: [stop])

        await settleDelegateHop()
        #expect(described.heights.isEmpty)
    }

    /// The start goes down before the leg that fetches the graph under it, so
    /// the first look finds no path. The leg landing is the second look, and
    /// there is no third.
    @Test("a stop nothing named is asked about its path once more when a leg lands")
    func thePathIsAskedAboutOnceMore() async {
        let ground = Ground()
        let (namer, described) = Self.namer(ground)
        let stops = [TrailWaypoint(coordinate: Self.spot)]
        namer.nameUnnamed(in: stops)
        await settleDelegateHop(until: "the first look to find nothing") { ground.trailAsks == 1 }

        ground.setTrail("Rinnkendlsteig")
        namer.lookAgainForTrails(in: stops)

        await settleDelegateHop(until: "the path to name the stop") { !described.names.isEmpty }
        #expect(described.names == ["Rinnkendlsteig"])

        namer.lookAgainForTrails(in: stops)
        await settleDelegateHop()
        #expect(ground.trailAsks == 2, "and never a third time")
    }
}
