//
//  HikeLinkLineTests.swift
//  OpenHikesTests
//
//  The streams beside a link's points: one value a point each, gaps filled,
//  a clock that never runs backwards, and pauses that survive thinning.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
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

    @Test("thinning keeps both ends, and moves a pause off a dropped point onto the next one kept")
    func thinning() {
        let route = Self.route(heights: Array(repeating: 500, count: 10), pausedAt: [5])
        let thinned = HikeLinkLine.thinned(route, keepingEvery: 3)
        // Kept: 0, 3, 6 and 9, which is also the last. Point 5's pause lands
        // on 6.
        #expect(thinned.count == 4)
        #expect(thinned.first == route.first)
        #expect(thinned.last == route.last)
        #expect(thinned.map(\.isPauseBoundary) == [false, false, true, false])
    }
}
