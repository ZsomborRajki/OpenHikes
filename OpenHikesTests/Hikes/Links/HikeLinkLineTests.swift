//
//  HikeLinkLineTests.swift
//  OpenHikesTests
//
//  The streams beside a link's points: one value a point each, gaps filled,
//  a clock that never runs backwards, and a thinning that keeps every pause
//  and every walked run it can (`HikeLinkThinningTests` reads a thinned
//  document as the web draws it).
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

@Suite("A link's line")
struct HikeLinkLineTests {
    private static let start = Date(timeIntervalSince1970: 1_780_000_000)

    /// Points a few metres apart northwards, with what each carries.
    private static func route(
        heights: [Double?],
        seconds: [Double?] = [],
        pausedAt: Set<Int> = []
    ) -> [RouteCoordinate] {
        heights.indices.map { index in
            RouteCoordinate(
                latitude: 47 + Double(index) * 1e-4,
                longitude: 12,
                elevation: heights[index],
                timestamp: seconds.indices.contains(index) ? seconds[index].map { start.addingTimeInterval($0) } : nil,
                boundary: pausedAt.contains(index) ? .paused : nil
            )
        }
    }

    @Test("a height missing between two is the one the distance between them gives")
    func heightsFilled() {
        let route = Self.route(heights: [nil, 100, nil, nil, 130, nil])
        let filled = HikeLinkLine.decimeters(of: route, along: HikeLinkLine.distances(along: route))
        #expect(filled == [1000, 1000, 1100, 1200, 1300, 1300])
    }

    @Test("a line with no height, or none a place on Earth has, sends no heights")
    func noHeights() {
        let route = Self.route(heights: [nil, nil, -20_000, 99_999])
        #expect(HikeLinkLine.decimeters(of: route, along: HikeLinkLine.distances(along: route)).isEmpty)
        #expect(HikeLinkLine(route: route, kind: .trail).elevations == nil)
    }

    @Test("seconds start at zero, fill a stretch drawn without times, and never run backwards")
    func secondsFilled() {
        let route = Self.route(
            heights: Array(repeating: nil, count: 6),
            seconds: [nil, 0, nil, 40, 35, 60]
        )
        let seconds = HikeLinkLine.seconds(of: route, along: HikeLinkLine.distances(along: route))
        #expect(seconds == [0, 0, 20, 40, 40, 60])
    }

    @Test("a trail sends no seconds, and a walk's breaks are the points its pauses end at")
    func trailAndBreaks() {
        let heights: [Double?] = Array(repeating: 500, count: 5)
        let trail = HikeLinkLine(route: Self.route(heights: heights, pausedAt: [0, 3]), kind: .trail)
        #expect(trail.seconds == nil)
        // A pause on the first point opens nothing.
        #expect(trail.breaks == [3])
    }

    @Test("thinning keeps both ends of every walked run, and spends the rest of the budget between them")
    func thinningKeepsRunEnds() {
        let route = Self.route(heights: Array(repeating: 500, count: 30), pausedAt: [10, 20])
        #expect(HikeLinkLine.thinned(route, toAtMost: 30) == route)

        let thinned = HikeLinkLine.thinned(route, toAtMost: 12)
        #expect(thinned.count == 12)
        for end in [0, 9, 10, 19, 20, 29] {
            #expect(thinned.contains(route[end]))
        }
        #expect(thinned.filter(\.isPauseBoundary).count == 2)
        #expect(thinned.trailRuns.walkedRuns.count == 3)
    }

    @Test("seven points in three walked runs keep all three while their ends fit, and the longest at three points")
    func thinningShortRuns() {
        // The issue's probe (#1989): a stride of three over the whole line
        // kept points 0, 3 and 6, both legs between them paused, and so no
        // walked leg at all.
        let route = Self.route(heights: Array(repeating: 500, count: 7), pausedAt: [2, 4])
        let ends = HikeLinkLine.thinned(route, toAtMost: 6)
        #expect(ends == [0, 1, 2, 3, 4, 6].map { route[$0] })
        #expect(ends.trailRuns.walkedRuns.count == 3)

        let three = HikeLinkLine.thinned(route, toAtMost: 3)
        #expect(three == [0, 4, 6].map { route[$0] })
        #expect(three.trailRuns.walkedRuns == [1..<3])
    }

    @Test("a lone fix keeps its place while every end fits, and is the first to give way")
    func thinningLoneFix() {
        // Point 3 has a pause on both sides of it.
        let route = Self.route(heights: Array(repeating: 500, count: 10), pausedAt: [3, 4])
        let roomy = HikeLinkLine.thinned(route, toAtMost: 7)
        #expect(roomy.count == 7)
        #expect(roomy.contains(route[3]))
        #expect(roomy.trailRuns.walkedRuns.count == 2)

        let tight = HikeLinkLine.thinned(route, toAtMost: 4)
        #expect(tight == [0, 2, 4, 9].map { route[$0] })
        #expect(tight.trailRuns.walkedRuns.count == 2)
    }

    /// Points along a meridian at `latitudes`, a pause arriving at each of
    /// `pausedAt`.
    private static func route(latitudes: [Double], pausedAt: Set<Int>) -> [RouteCoordinate] {
        latitudes.indices.map { index in
            RouteCoordinate(
                latitude: latitudes[index],
                longitude: 12,
                elevation: 500,
                timestamp: nil,
                boundary: pausedAt.contains(index) ? .paused : nil
            )
        }
    }

    /// Whether every walked run of `route` reaches a second spot as the
    /// document writes one: a run from a spot to the same spot draws nothing.
    private static func everyRunCoversGround(_ route: [RouteCoordinate]) -> Bool {
        route.trailRuns.walkedRuns.allSatisfy { run in
            Set(route[run].map { point in
                [point.latitude, point.longitude].map { Int(($0 * HikeLinkLine.coordinateFactor).rounded()) }
            }).count > 1
        }
    }

    @Test("a run that turns back keeps the point farthest from its start, so it is drawn out and back")
    func thinningRunTurningBack() {
        // Three runs of three points, the middle one out to point 4 and back
        // (PR #2004's review): the stride kept the outer runs' middles and
        // dropped point 4, so the middle run was drawn from a spot to itself.
        let route = Self.route(
            latitudes: [47, 47.0001, 47.0002, 47.0005, 47.0007, 47.0005, 47.001, 47.0011, 47.0012],
            pausedAt: [3, 6]
        )
        let thinned = HikeLinkLine.thinned(route, toAtMost: 8)
        #expect(thinned.contains(route[4]))
        #expect(thinned.trailRuns.walkedRuns.count == 3)
        #expect(Self.everyRunCoversGround(thinned))

        // A fix back is never on the very spot it left: 222 m out and back
        // to 3 m from the start, drawn by its ends alone, was a 3 m line.
        let nearly = Self.route(
            latitudes: [47, 47.0001, 47.0002, 47.0005, 47.0025, 47.000527, 47.001, 47.0011, 47.0012],
            pausedAt: [3, 6]
        )
        #expect(HikeLinkLine.thinned(nearly, toAtMost: 8).contains(nearly[4]))

        // With room for the stride, the turn is kept beside it.
        let long = Self.route(
            latitudes: (0..<20).map { 47 + Double($0) * 1e-4 } + [47.003, 47.0035, 47.003]
                + (0..<20).map { 47.004 + Double($0) * 1e-4 },
            pausedAt: [20, 23]
        )
        let strided = HikeLinkLine.thinned(long, toAtMost: 12)
        #expect(strided.count == 12)
        #expect(strided.contains(long[21]))
        #expect(Self.everyRunCoversGround(strided))
    }

    @Test("a run that turns back costs three points when runs give way, and is kept whole or not at all")
    func thinningTurningRunGivesWay() {
        // A short run, a long run out and back, and a short run: the long
        // one is kept by its ends and its turn, and the first short one gives
        // way.
        let route = Self.route(latitudes: [47, 47.0001, 47.0005, 47.002, 47.0005, 47.003, 47.0031], pausedAt: [2, 5])
        let thinned = HikeLinkLine.thinned(route, toAtMost: 5)
        #expect(thinned.map(\.latitude) == [0, 2, 3, 4, 6].map { route[$0].latitude })
        #expect(thinned.trailRuns.walkedRuns == [1..<4])
        #expect(Self.everyRunCoversGround(thinned))
    }

    @Test("a run that gives way leaves its pause on the next point kept, the line's last point too")
    func thinningRunGivesWay() {
        let route = Self.route(heights: Array(repeating: 500, count: 8), pausedAt: [6])
        let thinned = HikeLinkLine.thinned(route, toAtMost: 3)
        // The short run 6–7 gave way, and the finish stays where it was, a
        // pause before it rather than a leg walked from point 5.
        #expect(thinned.map(\.latitude) == [0, 5, 7].map { route[$0].latitude })
        #expect(thinned.map(\.isPauseBoundary) == [false, false, true])
        #expect(thinned.trailRuns.walkedRuns == [0..<2])
        // Two points are as thin as a line gets.
        #expect(HikeLinkLine.thinned(route, toAtMost: 1).count == 2)
    }

    @Test("a run that does not fit leaves the rest of the budget to the shorter runs after it")
    func thinningSkipsARunThatDoesNotFit() {
        // A run of 30 m from the start, one 111 m out and back, one of 50 m,
        // and one of a metre to the finish (PR #2004's review). Stopping at
        // the first run that did not fit dropped every run after it.
        let route = Self.route(
            latitudes: [47, 47.00027, 47.001, 47.002, 47.001, 47.003, 47.00345, 47.004, 47.004009],
            pausedAt: [2, 5, 7]
        )
        // The 50 m run needs two more points than the turning run leaves,
        // and the start's run one.
        let six = HikeLinkLine.thinned(route, toAtMost: 6)
        #expect(six.map(\.latitude) == [0, 1, 2, 3, 4, 8].map { route[$0].latitude })
        #expect(six.trailRuns.walkedRuns == [0..<2, 2..<5])
        // The turning run needs five with the line's ends, so the 50 m run
        // is drawn rather than none.
        let four = HikeLinkLine.thinned(route, toAtMost: 4)
        #expect(four.map(\.latitude) == [0, 5, 6, 8].map { route[$0].latitude })
        #expect(four.trailRuns.walkedRuns == [1..<3])
    }
}
