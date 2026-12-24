//
//  HikeLinkLineTests.swift
//  OpenHikesTests
//
//  The streams beside a link's points: one value a point each, gaps filled,
//  a clock that never runs backwards, and a thinning that keeps every pause
//  and, while their ends fit, every walked run (`HikeLinkThinningTests` reads
//  a thinned document as the web draws it).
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

    @Test("a lone fix costs one point, and keeps its place while every end fits")
    func thinningLoneFix() {
        // Point 3 has a pause on both sides of it.
        let route = Self.route(heights: Array(repeating: 500, count: 10), pausedAt: [3, 4])
        let thinned = HikeLinkLine.thinned(route, toAtMost: 7)
        #expect(thinned.count == 7)
        #expect(thinned.contains(route[3]))
        #expect(thinned.trailRuns.walkedRuns.count == 2)
    }

    @Test("with no room for the runs' ends, start and finish stay, and a pause left out moves to the next point")
    func thinningBelowTheRunEnds() {
        let route = Self.route(heights: Array(repeating: 500, count: 8), pausedAt: [6])
        let thinned = HikeLinkLine.thinned(route, toAtMost: 3)
        #expect(thinned.map(\.latitude) == [0, 4, 7].map { route[$0].latitude })
        #expect(thinned.map(\.isPauseBoundary) == [false, false, true])
        // Two points are as thin as a line gets.
        #expect(HikeLinkLine.thinned(route, toAtMost: 1).map(\.latitude) == [0, 7].map { route[$0].latitude })
    }
}
