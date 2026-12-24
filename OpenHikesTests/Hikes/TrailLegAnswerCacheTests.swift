//
//  TrailLegAnswerCacheTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail leg answer cache")
struct TrailLegAnswerCacheTests {
    private static func ends(_ latitude: Double) -> TrailLegEnds {
        TrailLegEnds(
            start: RouteCoordinate(latitude: latitude, longitude: 12.83),
            end: RouteCoordinate(latitude: latitude + 0.001, longitude: 12.83)
        )
    }

    /// One per travel mode, each living as long as the app does, so an
    /// unbounded one grows with every leg ever asked.
    @Test("a router's answers are bounded, oldest first")
    func theCacheIsBounded() {
        var cache = TrailLegAnswerCache<TrailLegRoute>()
        let first = Self.ends(47.0)
        cache.store(.straight(along: first, .snapped), for: first)
        let later = (1...cache.capacity).map { Self.ends(47.0 + Double($0) / 100) }
        cache.store(.straight(along: later[0], .snapped), for: later[0])
        // Answered again once another has been: in a second slot, it would
        // push that other one out below.
        cache.store(.straight(along: first, .unmapped(.noPathBetween)), for: first)
        #expect(cache[first]?.snap == .unmapped(.noPathBetween))

        for ends in later.dropFirst() {
            cache.store(.straight(along: ends, .snapped), for: ends)
        }

        #expect(cache[first] == nil)
        #expect(later.allSatisfy { cache[$0] != nil }, "as many as there is room for, in one slot each")
    }
}
