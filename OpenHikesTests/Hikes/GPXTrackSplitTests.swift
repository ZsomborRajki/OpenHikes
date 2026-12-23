//
//  GPXTrackSplitTests.swift
//  OpenHikesTests
//
//  The split measures a waypoint only against the blocks of a track it could
//  touch. These hold it to the answers measuring every piece of every track
//  gives: the nearer track wins, and a waypoint goes to one track or to none.
//
//  Nothing here is timed. A clock in a hosted suite measures the machine.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

@Suite("GPX track split")
struct GPXTrackSplitTests {
    /// A seeded generator, so a failure is the same inputs on every run.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    /// How far `item` is from the nearest walked leg of `route`, or from a fix
    /// with a pause on both sides, measuring every one of them.
    private static func offRouteMeters(of item: CLLocationCoordinate2D, along route: [RouteCoordinate]) -> Double? {
        guard route.count > 1 else { return nil }
        let distances = route.indices.map { index in
            let here = route[index].clCoordinate
            let startsRun = index == 0 || route[index].isPauseBoundary
            let endsRun = index == route.count - 1 || route[index + 1].isPauseBoundary
            guard startsRun else {
                let start = route[index - 1].clCoordinate
                return RouteGeometry.project(item, onSegmentFrom: start, to: here).offRouteMeters
            }
            return endsRun ? RouteGeometry.distanceMeters(from: item, to: here) : .infinity
        }
        return distances.min()
    }

    /// The items each route takes, by index, measuring every piece of every
    /// route.
    private static func measuredWhole(_ items: [CLLocationCoordinate2D], to routes: [[RouteCoordinate]]) -> [[Int]] {
        var assigned = Array(repeating: [Int](), count: routes.count)
        for (index, item) in items.enumerated() {
            let nearest = routes.indices
                .compactMap { route in
                    offRouteMeters(of: item, along: routes[route]).map { (route, $0) }
                }
                .min { $0.1 < $1.1 }
            if let nearest, nearest.1 <= TrailPlaceAnchor.touchedOffRouteMeters {
                assigned[nearest.0].append(index)
            }
        }
        return assigned
    }

    private static func split(_ items: [CLLocationCoordinate2D], to routes: [[RouteCoordinate]]) -> [[Int]] {
        GPXTrackSplit(routes).assign(Array(items.indices)) { items[$0] }
    }

    /// `east` and `north` metres from `origin`, across ±180° if it comes to it.
    private static func moved(
        _ origin: CLLocationCoordinate2D,
        east: Double,
        north: Double
    ) -> CLLocationCoordinate2D {
        let metersPerDegree = 111_195.0
        return CLLocationCoordinate2D(
            latitude: origin.latitude + north / metersPerDegree,
            longitude: RouteGeometry.normalizedLongitude(
                origin.longitude + east / (metersPerDegree * cos(origin.latitude * .pi / 180))
            )
        )
    }

    /// A route that wanders off from `start`: mostly short legs, one in ten
    /// of up to most of a kilometre, a pause now and then,
    /// and one fix with a pause on both sides of it.
    private static func wander(
        from start: CLLocationCoordinate2D,
        using generator: inout SplitMix
    ) -> [RouteCoordinate] {
        var route: [RouteCoordinate] = []
        var here = start
        var bearing = Double.random(in: 0..<(2 * .pi), using: &generator)
        for index in 0..<250 {
            let paused = index > 0 && (Int.random(in: 0..<25, using: &generator) == 0 || index == 125 || index == 126)
            route.append(
                RouteCoordinate(latitude: here.latitude, longitude: here.longitude, boundary: paused ? .paused : nil)
            )
            bearing += Double.random(in: -0.6...0.6, using: &generator)
            let length = Int.random(in: 0..<10, using: &generator) == 0
                ? Double.random(in: 300...900, using: &generator)
                : Double.random(in: 2...60, using: &generator)
            here = moved(here, east: sin(bearing) * length, north: cos(bearing) * length)
        }
        return route
    }

    /// The review's benchmark, at a suite's size: a track of a thousand fixes
    /// about a metre apart, a distant one of two, and waypoints along the
    /// first — half on it, half scattered to twice the touching distance
    /// either side.
    @Test("a day's track and the waypoints along it are shared out as measuring every leg shares them")
    func waypointsAlongADaysTrack() {
        let track = (0..<1000).map { RouteCoordinate(latitude: 47 + 0.00001 * Double($0), longitude: 12) }
        let distant = [RouteCoordinate(latitude: 50, longitude: 20), RouteCoordinate(latitude: 50.01, longitude: 20)]
        var generator = SplitMix(state: 1037)
        let onIt = (0..<500).map { CLLocationCoordinate2D(latitude: 47 + 0.00002 * Double($0), longitude: 12) }
        let either = (0..<500).map { _ in
            Self.moved(
                CLLocationCoordinate2D(latitude: Double.random(in: 47...47.01, using: &generator), longitude: 12),
                east: Double.random(in: -100...100, using: &generator),
                north: 0
            )
        }
        let items = onIt + either

        let split = Self.split(items, to: [track, distant])

        #expect(split == Self.measuredWhole(items, to: [track, distant]))
        #expect(Array(split[0].prefix(onIt.count)) == Array(onIt.indices))
        #expect(split[1].isEmpty)
    }

    /// Three routes wandering from one start, so many waypoints lie near two
    /// or three of them: far north, where a degree of longitude is a few
    /// kilometres; across the antimeridian; and at 0°.
    @Test(
        "wandering routes with pauses and long legs are shared out as measuring every piece shares them",
        arguments: [(46.5, 11.5), (84.0, 30.0), (-84.0, -60.0), (10.0, 179.995), (0.0, 0.0)]
    )
    func wanderingRoutes(latitude: Double, longitude: Double) {
        var generator = SplitMix(state: 1050)
        let start = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let routes = (0..<3).map { _ in Self.wander(from: start, using: &generator) }
        let items = (0..<600).map { _ in
            let route = routes[Int.random(in: routes.indices, using: &generator)]
            return Self.moved(
                route[Int.random(in: route.indices, using: &generator)].clCoordinate,
                east: Double.random(in: -150...150, using: &generator),
                north: Double.random(in: -150...150, using: &generator)
            )
        }

        let split = Self.split(items, to: routes)

        #expect(split == Self.measuredWhole(items, to: routes))
        #expect(split.joined().count > items.count / 4, "enough of them lie on a route for the comparison to mean much")
    }

    /// At the touching distance itself, east and west of a line running north,
    /// where a block's margin is narrowest against what it must hold: up to
    /// right beside either pole, and with the antimeridian between the line
    /// and the waypoints on one side of it.
    @Test(
        "at the touching distance the split agrees with measuring every piece",
        arguments: [0.0, 45.0, 70.0, 84.0, 89.9, -84.0, -89.9], [7.0, 180.0, -179.9999]
    )
    func atTheTouchingDistance(latitude: Double, longitude: Double) {
        let line = (0..<20).map { RouteCoordinate(latitude: latitude + 0.0005 * Double($0), longitude: longitude) }
        let beside = CLLocationCoordinate2D(latitude: latitude + 0.0042, longitude: longitude)
        let items = stride(from: 49.0, through: 51.0, by: 0.05).flatMap { meters in
            [Self.moved(beside, east: meters, north: 0), Self.moved(beside, east: -meters, north: 0)]
        }

        let split = Self.split(items, to: [line])

        #expect(split == Self.measuredWhole(items, to: [line]))
        #expect(!split[0].isEmpty && split[0].count < items.count, "the touching distance falls among them")
    }

    /// A route reaching more than half way round the world, and one whose
    /// every leg is a degree long.
    @Test("routes with very long legs are shared out as measuring every leg shares them")
    func routesWithVeryLongLegs() {
        let alongTheEquator = { (longitudes: StrideThrough<Double>) in
            longitudes.map { RouteCoordinate(latitude: 0, longitude: $0) }
        }
        let halfwayRound = alongTheEquator(stride(from: -100, through: 100, by: 1))
        let longLegs = alongTheEquator(stride(from: -80, through: 80, by: 1))
        // On the line, 33 m north of it, and 67 m north of it.
        let items = stride(from: -70.0, through: 70.0, by: 0.5).flatMap { longitude in
            [0.0, 0.0003, 0.0006].map { CLLocationCoordinate2D(latitude: $0, longitude: longitude) }
        }

        for route in [halfwayRound, longLegs] {
            let split = Self.split(items, to: [route])
            #expect(split == Self.measuredWhole(items, to: [route]))
            #expect(split[0].count == 2 * items.count / 3)
        }
    }

    /// A block a hair short of half a turn wide: the waypoint is metres past
    /// its east end, and from its first fix the short way there is west.
    @Test("a waypoint just past the end of a track half way round the world lies on it")
    func pastTheEndOfHalfATurn() {
        let route = [0, 90, 179.9999].map { RouteCoordinate(latitude: 0, longitude: $0) }
        let item = CLLocationCoordinate2D(latitude: 0, longitude: -179.9998)

        #expect(Self.split([item], to: [route]) == [[0]])
        #expect(Self.measuredWhole([item], to: [route]) == [[0]])
    }

    /// A file with the same track twice: a waypoint on it is as near to both,
    /// and goes to the first.
    @Test("a waypoint as near to two tracks goes to the first")
    func aTieGoesToTheFirst() {
        let track = (0..<200).map { RouteCoordinate(latitude: 47 + 0.0001 * Double($0), longitude: 12) }
        let items = (0..<50).map { CLLocationCoordinate2D(latitude: 47 + 0.0004 * Double($0), longitude: 12.0002) }

        let split = Self.split(items, to: [track, track])

        #expect(split == [Array(items.indices), []])
        #expect(split == Self.measuredWhole(items, to: [track, track]))
    }

    /// A file's places and photographs are shared out along one split of its
    /// routes. Each kind goes where measuring every
    /// piece sends it, in its own order: across pauses and long legs, in the
    /// far north and across the antimeridian, and to the first of a track the
    /// file holds twice.
    @Test(
        "two kinds shared out along one split go where each would go alone",
        arguments: [(46.5, 11.5), (84.0, 30.0), (10.0, 179.995)]
    )
    func twoKindsAlongOneSplit(latitude: Double, longitude: Double) {
        var generator = SplitMix(state: 1710)
        let start = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let wandering = (0..<3).map { _ in Self.wander(from: start, using: &generator) }
        let routes = wandering + [wandering[0]]
        let items = (0..<600).map { _ in
            let route = wandering[Int.random(in: wandering.indices, using: &generator)]
            return Self.moved(
                route[Int.random(in: route.indices, using: &generator)].clCoordinate,
                east: Double.random(in: -150...150, using: &generator),
                north: Double.random(in: -150...150, using: &generator)
            )
        }
        let isPlace = { (index: Int) in index.isMultiple(of: 3) }
        let places = items.indices.filter(isPlace)
        let photographs = items.indices.filter { !isPlace($0) }

        let split = GPXTrackSplit(routes)
        let placed = split.assign(places) { items[$0] }
        let photographed = split.assign(photographs) { items[$0] }

        let whole = Self.measuredWhole(items, to: routes)
        #expect(placed == whole.map { $0.filter(isPlace) })
        #expect(photographed == whole.map { $0.filter { !isPlace($0) } })
        #expect(placed == GPXTrackSplit(routes).assign(places) { items[$0] })
        #expect(placed[3].isEmpty && photographed[3].isEmpty, "the track held twice goes to its first")
        #expect(photographed.joined().count > photographs.count / 4, "enough lie on a route to mean much")
    }

    /// One kind alone is the answer it gets alone, and neither is a list of
    /// nothing for every route.
    @Test("one kind alone, or neither, is shared out as it would be alone")
    func oneKindOrNeither() {
        let line = (0..<20).map { RouteCoordinate(latitude: 47 + 0.0005 * Double($0), longitude: 7) }
        let onIt = (0..<10).map { CLLocationCoordinate2D(latitude: 47 + 0.001 * Double($0), longitude: 7) }
        let indices = Array(onIt.indices)

        let one = GPXTrackSplit([line])
        let two = GPXTrackSplit([line, line])

        #expect(one.assign(indices) { onIt[$0] } == [indices])
        #expect(one.assign([Int]()) { onIt[$0] } == [[]])
        #expect(two.assign([Int]()) { onIt[$0] } == [[], []])
    }
}
