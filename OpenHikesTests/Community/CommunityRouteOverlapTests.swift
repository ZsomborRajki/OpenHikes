//
//  CommunityRouteOverlapTests.swift
//  OpenHikesTests
//
//  Whether two routes are the same walk.
//
//  What the community list has to avoid is two entries for one trail, and no
//  two recordings of a path are ever identical — so what is measured is
//  coverage, and these fix the three things a coverage measure can get wrong:
//  the direction it is asymmetric in, whether it survives a route recorded at
//  a different point density, and whether it says no to two walks that have
//  nothing to do with each other.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Community route overlap")
struct CommunityRouteOverlapTests {
    /// A straight line north from a fixed point, `count` points spread over
    /// `meters`. Built from a metre offset rather than from typed-out
    /// coordinates so that a test can say what it means — "the same line,
    /// thirty metres east" — and so the distances are the ones being asserted
    /// rather than whatever six decimal places happened to produce.
    private static func line(
        meters: Double,
        count: Int,
        eastOffset: Double = 0,
        startingAt startMeters: Double = 0,
        latitude baseLatitude: Double = 47.6,
        longitude baseLongitude: Double = 12.87
    ) -> [RouteCoordinate] {
        let metersPerDegreeLatitude = 111_320.0
        let metersPerDegreeLongitude = metersPerDegreeLatitude * cos(baseLatitude * .pi / 180)
        return (0..<count).map { step in
            let along = startMeters + meters * Double(step) / Double(max(count - 1, 1))
            return RouteCoordinate(
                latitude: baseLatitude + along / metersPerDegreeLatitude,
                longitude: RouteGeometry.normalizedLongitude(
                    baseLongitude + eastOffset / metersPerDegreeLongitude
                )
            )
        }
    }

    @Test("a route is fully covered by itself")
    func identical() {
        let route = Self.line(meters: 3000, count: 120)
        #expect(CommunityRouteOverlap.coverage(of: route, by: route) == 1)
        #expect(CommunityRouteOverlap.isDuplicate(route, of: route))
    }

    /// The case the tolerance exists for: two honest recordings of one path
    /// differ by more than a receiver's error — opposite sides of a track, a
    /// switchback cut on one pass and not the other.
    @Test("the same path walked a little to one side is still the same path")
    func withinTolerance() {
        let first = Self.line(meters: 3000, count: 120)
        let second = Self.line(meters: 3000, count: 120, eastOffset: 20)
        #expect(CommunityRouteOverlap.isDuplicate(first, of: second))
    }

    /// And the other side of it. A parallel trail on the far side of a valley
    /// is a different walk, however similar its shape.
    @Test("a parallel path far enough away is a different walk")
    func beyondTolerance() {
        let first = Self.line(meters: 3000, count: 120)
        let second = Self.line(meters: 3000, count: 120, eastOffset: 300)
        #expect(CommunityRouteOverlap.coverage(of: first, by: second) == 0)
        #expect(!CommunityRouteOverlap.isDuplicate(first, of: second))
    }

    /// **The asymmetry, which is the whole design.**
    ///
    /// A short walk along the first stretch of a long published one adds
    /// nothing to the list and is refused. The long one is not a duplicate of
    /// the short one — it is mostly ground the short one never touches — and
    /// refusing it would be the rule firing backwards.
    @Test("a short walk inside a long one is a duplicate, and not the other way round")
    func asymmetric() {
        let long = Self.line(meters: 10_000, count: 400)
        let short = Self.line(meters: 2000, count: 80)

        #expect(CommunityRouteOverlap.isDuplicate(short, of: long))
        #expect(!CommunityRouteOverlap.isDuplicate(long, of: short))
    }

    /// Two walks from one car park share their approach and are different
    /// hikes. This is the case the fraction is set where it is to allow.
    @Test("sharing an approach is not sharing a walk")
    func sharedApproach() {
        let first = Self.line(meters: 6000, count: 240)
        // The same first kilometre, then away to the east for five more.
        let shared = Self.line(meters: 1000, count: 40)
        let away = Self.line(meters: 5000, count: 200, eastOffset: 2000, startingAt: 1000)
        let second = shared + away

        #expect(!CommunityRouteOverlap.isDuplicate(second, of: first))
    }

    /// The other route is measured by its legs and not by its points: one with
    /// a point every 250 m, as a GPX from another provider can have, would
    /// otherwise report almost no overlap with a walk straight down the middle
    /// of it.
    @Test("a sparsely recorded route still covers a dense one")
    func sparseAgainstDense() {
        let sparse = Self.line(meters: 5000, count: 21)
        let dense = Self.line(meters: 5000, count: 500)

        #expect(CommunityRouteOverlap.isDuplicate(dense, of: sparse))
    }

    /// A loop of 800 m across, `count` points clockwise from its northern end.
    private static func loop(count: Int) -> [RouteCoordinate] {
        (0..<count).map { step in
            let angle = 2 * Double.pi * Double(step) / Double(count)
            return RouteCoordinate(
                latitude: 47.6 + 400 * cos(angle) / RouteGeometry.metersPerDegreeLatitude,
                longitude: 12.87 + 400 * sin(angle) / RouteGeometry.metersPerDegreeLongitude(atLatitude: 47.6)
            )
        }
    }

    /// Every other route here runs north, where the samples share one easting.
    /// A loop's go out and come back, and each leg still has to find its own.
    @Test("a loop is the same walk whichever way round it goes, and half of it is not")
    func loopEitherWayRound() {
        let loop = Self.loop(count: 200)

        #expect(CommunityRouteOverlap.coverage(of: loop, by: loop.reversed()) == 1)
        #expect(!CommunityRouteOverlap.isDuplicate(loop, of: Array(loop.prefix(100))))
        #expect(CommunityRouteOverlap.isDuplicate(Array(loop.prefix(100)), of: loop))
    }

    /// Such a point is on nothing and covers nothing, and the rest of its route
    /// is measured all the same.
    @Test("a point that is not a number is not covered, and spoils no other")
    func unreadablePoint() {
        let loop = Self.loop(count: 200)
        var broken = loop
        for index in [50, 51, 120, 190] {
            broken[index].latitude = .nan
            broken[index].longitude = .nan
        }

        #expect(CommunityRouteOverlap.coverage(of: broken, by: loop) == 196.0 / 200)
        #expect(CommunityRouteOverlap.coverage(of: loop, by: broken) > 0.95)
        #expect(CommunityRouteOverlap.coverage(of: [broken[50]], by: [broken[50]]) == 0)
    }

    @Test("an empty route covers nothing and is covered by nothing")
    func empties() {
        let route = Self.line(meters: 3000, count: 120)
        #expect(CommunityRouteOverlap.coverage(of: [], by: route) == 0)
        #expect(CommunityRouteOverlap.coverage(of: route, by: []) == 0)
        #expect(CommunityRouteOverlap.coverage(of: [], by: []) == 0)
    }

    /// Two walks on different continents share no ground.
    @Test("walks in different places do not overlap")
    func farApart() {
        let alps = Self.line(meters: 3000, count: 120)
        let elsewhere = [
            RouteCoordinate(latitude: -33.8, longitude: 151.2),
            RouteCoordinate(latitude: -33.81, longitude: 151.21),
        ]
        #expect(CommunityRouteOverlap.coverage(of: alps, by: elsewhere) == 0)
        #expect(CommunityRouteOverlap.coverage(of: elsewhere, by: alps) == 0)
    }

    /// A single point is a hike with no length, refused long before this by
    /// the distance floor — but the geometry must not divide by zero on the
    /// way past.
    @Test("a one-point route is handled rather than crashed on")
    func singlePoint() {
        let route = Self.line(meters: 3000, count: 120)
        let point = [route[0]]
        #expect(CommunityRouteOverlap.coverage(of: point, by: route) == 1)
        #expect(CommunityRouteOverlap.coverage(of: route, by: point) < 1)
    }

    /// The sample is spread through the walk rather than taken off the front,
    /// so a long route's second half cannot be ignored. Asserted through a
    /// pair where only the first half matches: sampling the front alone would
    /// call this a duplicate.
    @Test("a long route is sampled across its whole length")
    func samplingIsEven() {
        let published = Self.line(meters: 4000, count: 160)
        let firstHalfThenAway = Self.line(meters: 4000, count: 2000)
            + Self.line(meters: 4000, count: 2000, eastOffset: 5000, startingAt: 4000)

        #expect(firstHalfThenAway.count > CommunityRouteOverlap.sampleLimit)
        #expect(!CommunityRouteOverlap.isDuplicate(firstHalfThenAway, of: published))
    }

    // MARK: - Away from the equator and at the date line

    /// Two parallel lines at 60° north, 0.0005° of longitude apart: about 28 m
    /// there, inside the tolerance, and 56 m by the equator's degree, outside
    /// it.
    @Test("parallel lines a few tens of metres apart at 60° north are one path")
    func highLatitudeDegreeApart() {
        let first = (0..<120).map { step in
            RouteCoordinate(latitude: 60 + Double(step) * 0.0002, longitude: 10)
        }
        let second = first.map { RouteCoordinate(latitude: $0.latitude, longitude: 10.0005) }

        #expect(CommunityRouteOverlap.coverage(of: first, by: second) == 1)
        #expect(CommunityRouteOverlap.isDuplicate(first, of: second))
    }

    /// Just inside the tolerance and just outside it, at every latitude from
    /// the equator to the Arctic: a line 38 m off is covered wherever it is
    /// walked and one 42 m off is not.
    @Test(
        "the tolerance is the same number of metres at every latitude",
        arguments: [0.0, 1.0, 47.0, 60.0, 80.0, -60.0]
    )
    func toleranceHoldsAtLatitude(_ latitude: Double) {
        let route = Self.line(meters: 1000, count: 60, latitude: latitude)
        let inside = Self.line(meters: 1000, count: 60, eastOffset: 38, latitude: latitude)
        let outside = Self.line(meters: 1000, count: 60, eastOffset: 42, latitude: latitude)

        #expect(CommunityRouteOverlap.coverage(of: route, by: inside) == 1)
        #expect(CommunityRouteOverlap.coverage(of: inside, by: route) == 1)
        #expect(CommunityRouteOverlap.coverage(of: route, by: outside) == 0)
        #expect(CommunityRouteOverlap.coverage(of: outside, by: route) == 0)
    }

    /// Two lines either side of the antimeridian, neither crossing it: their
    /// longitudes are at opposite ends of the range, and they are a few metres
    /// apart on the ground.
    @Test(
        "lines either side of the antimeridian are measured the short way round",
        arguments: [0.0, 60.0, -45.0]
    )
    func eitherSideOfTheAntimeridian(_ latitude: Double) {
        let west = Self.line(meters: 1000, count: 60, eastOffset: -19, latitude: latitude, longitude: 180)
        let east = Self.line(meters: 1000, count: 60, eastOffset: 19, latitude: latitude, longitude: 180)
        let farEast = Self.line(meters: 1000, count: 60, eastOffset: 23, latitude: latitude, longitude: 180)

        #expect(west.allSatisfy { $0.longitude > 179 })
        #expect(east.allSatisfy { $0.longitude < -179 })
        #expect(CommunityRouteOverlap.coverage(of: west, by: east) == 1)
        #expect(CommunityRouteOverlap.coverage(of: east, by: west) == 1)
        #expect(CommunityRouteOverlap.coverage(of: west, by: farEast) == 0)
        #expect(CommunityRouteOverlap.coverage(of: farEast, by: west) == 0)
    }

    /// A sparse route whose one leg crosses the antimeridian runs the short way
    /// across it, over ground outside the range its own longitudes span.
    @Test("a leg across the antimeridian covers the ground between its ends")
    func legAcrossTheAntimeridian() {
        let sparse = [
            RouteCoordinate(latitude: 0, longitude: 179.99),
            RouteCoordinate(latitude: 0, longitude: -179.99),
        ]
        let along = (0...40).map { step in
            RouteCoordinate(latitude: 0, longitude: 179.995 + Double(step) * 0.0001)
        }
        let beside = along.map { RouteCoordinate(latitude: 0.0005, longitude: $0.longitude) }

        #expect(CommunityRouteOverlap.coverage(of: along, by: sparse) == 1)
        #expect(CommunityRouteOverlap.coverage(of: beside, by: sparse) == 0)
    }

    // MARK: - A pause is not trail

    /// Two walked pieces with a four-kilometre transfer between them, a drive
    /// or a lift the recording was paused across (see *The app* in AGENTS.md).
    private static let pausedTransfer = [
        RouteCoordinate(latitude: 47, longitude: 19),
        RouteCoordinate(latitude: 47.01, longitude: 19),
        RouteCoordinate(latitude: 47.05, longitude: 19, boundary: .paused),
        RouteCoordinate(latitude: 47.06, longitude: 19),
    ]

    /// A straight line north along longitude 19, `count` points from one
    /// latitude to another.
    private static func meridian(from start: Double, to end: Double, count: Int = 60) -> [RouteCoordinate] {
        (0..<count).map { step in
            RouteCoordinate(
                latitude: start + (end - start) * Double(step) / Double(count - 1),
                longitude: 19
            )
        }
    }

    /// The ground a recording was paused across was never walked, so a hike
    /// along it is a different walk, however neatly it fits between the two
    /// pieces.
    @Test("a walk through another hike's paused transfer is not a retread of it")
    func pausedTransferIsNotTrail() {
        let between = Self.meridian(from: 47.02, to: 47.04)

        #expect(CommunityRouteOverlap.coverage(of: between, by: Self.pausedTransfer) == 0)
        #expect(!CommunityRouteOverlap.isDuplicate(between, of: Self.pausedTransfer))
    }

    /// The control: each walked piece is still trail, so a walk along either
    /// one is a retread.
    @Test("a walk along either walked piece is still a retread", arguments: [47.0, 47.05])
    func walkedPieceIsTrail(_ start: Double) {
        let along = Self.meridian(from: start, to: start + 0.01)

        #expect(CommunityRouteOverlap.coverage(of: along, by: Self.pausedTransfer) == 1)
        #expect(CommunityRouteOverlap.isDuplicate(along, of: Self.pausedTransfer))
    }

    /// A fix with a pause on both sides — a GPX `<trkseg>` of one point — is
    /// still somewhere the hiker was, so it covers the ground beside it; only
    /// the legs to and from it are left out.
    @Test("a lone fix between two pauses is kept, and the legs to it are not")
    func loneFixIsKept() {
        let route = [
            RouteCoordinate(latitude: 47, longitude: 19),
            RouteCoordinate(latitude: 47.01, longitude: 19),
            RouteCoordinate(latitude: 47.03, longitude: 19, boundary: .paused),
            RouteCoordinate(latitude: 47.05, longitude: 19, boundary: .paused),
            RouteCoordinate(latitude: 47.06, longitude: 19),
        ]
        let atFix = [RouteCoordinate(latitude: 47.03, longitude: 19)]
        let onPausedLegs = [
            RouteCoordinate(latitude: 47.02, longitude: 19),
            RouteCoordinate(latitude: 47.04, longitude: 19),
        ]

        #expect(CommunityRouteOverlap.coverage(of: atFix, by: route) == 1)
        #expect(CommunityRouteOverlap.coverage(of: onPausedLegs, by: route) == 0)
    }
}
