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
}
