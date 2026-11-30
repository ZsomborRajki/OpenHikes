//
//  RouteProgressTests.swift
//  OpenHikesSharedTests
//
//  The progress arithmetic every surface calls: the clamp below the start
//  and past the end, and the refusal of a route with no length.
//

import Foundation
@testable import OpenHikesShared
import Testing

@Suite("Route progress")
struct RouteProgressTests {
    @Test("a position along the route is its share of the whole")
    func fractionAlongTheRoute() {
        #expect(RouteProgress.fraction(along: 2500, of: 10_000) == 0.25)
        #expect(RouteProgress.remaining(along: 2500, of: 10_000) == 7500)
    }

    @Test("a position before the start reads as the start")
    func clampsBelowZero() {
        #expect(RouteProgress.fraction(along: -40, of: 10_000) == 0)
        #expect(RouteProgress.remaining(along: -40, of: 10_000) == 10_040)
    }

    @Test("a position past the end reads as the end, with nothing left")
    func clampsPastTheEnd() {
        #expect(RouteProgress.fraction(along: 10_250, of: 10_000) == 1)
        #expect(RouteProgress.remaining(along: 10_250, of: 10_000) == 0)
    }

    @Test("a route of no length has no fraction")
    func refusesARouteOfNoLength() {
        #expect(RouteProgress.fraction(along: 0, of: 0) == nil)
        #expect(RouteProgress.fraction(along: 12, of: 0) == nil)
        #expect(RouteProgress.remaining(along: 12, of: 0) == 0)
    }
}
