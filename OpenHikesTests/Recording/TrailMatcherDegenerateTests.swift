//
//  TrailMatcherDegenerateTests.swift
//  OpenHikesTests
//
//  The inputs at the edge of what ``TrailMatcher/match(points:graph:gapDistances:)``
//  can be asked. The count in its guard is load-bearing: the legs behind it run
//  over `1..<points.count`, which traps for no fixes and gives one fix back as
//  no route at all.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Trail matcher degenerate input")
struct TrailMatcherDegenerateTests {
    private let point = FixtureFix(elevation: 600)

    /// One straight way, so that nothing is ambiguous but the input.
    private func straightGraph() -> TrailGraph {
        TrailGraph(
            points: [1: (47.6300, 12.8600), 2: (47.6300, 12.8620)],
            ways: [FixtureWay(id: 10, through: [1, 2], name: "Straight Trail")]
        )
    }

    private func isFinite(_ point: RecordingPoint) -> Bool {
        point.latitude.isFinite && point.longitude.isFinite
    }

    // MARK: - Too little to match

    /// The fix is 5.6 m off a named trail, near enough to be matched to it.
    @Test("a single fix is returned untouched and unmatched")
    func singlePointIsNotMatched() {
        let points = [point(47.63005, 12.8610, at: 0)]

        let result = TrailMatcher.match(points: points, graph: straightGraph())

        #expect(result.points == points)
        #expect(result.legs.isEmpty)
        #expect(result.matchedLegCount == 0)
        #expect(result.ambiguousLegs.isEmpty)
        #expect(result.matchedTrailName == nil)
        #expect(result.currentTrail == nil)
        #expect(!RouteReviewSection.pointsMoved(result.points, from: points))
    }

    /// Stop saves what the choices resolve to, and here there are no legs to
    /// build it from.
    @Test("resolving a single-fix result returns the fix")
    func singlePointSurvivesResolution() {
        let points = [point(47.63005, 12.8610, at: 0)]

        let result = TrailMatcher.match(points: points, graph: straightGraph())

        #expect(result.points(resolving: [:]) == points)
        #expect(result.points(resolving: [0: .gps]) == points)
    }

    @Test("no fixes produce no route and no legs")
    func emptyInputIsEmpty() {
        let result = TrailMatcher.match(points: [], graph: straightGraph())

        #expect(result.points.isEmpty)
        #expect(result.legs.isEmpty)
        #expect(result.matchedTrailName == nil)
    }

    /// No legs, unlike a walk the matcher looked at and abstained on: see
    /// ``walkFarFromTheGraphKeepsItsFixes()``.
    @Test("an empty graph returns the fixes with no legs at all")
    func emptyGraphIsReturnedUnmatched() {
        let points = [
            point(47.6300, 12.8600, at: 0),
            point(47.6300, 12.8610, at: 60),
            point(47.6300, 12.8620, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: .empty)

        #expect(result.points == points)
        #expect(result.legs.isEmpty)
        #expect(result.matchedLegCount == 0)
    }

    // MARK: - Enough fixes, nothing to match them to

    /// 63 km from the only mapped trail, the legs are still built and carry no
    /// trail: ``RouteReviewSection/sections(in:)`` finds the stretches to check
    /// in them.
    @Test("a walk far from the graph keeps its fixes and reports empty legs")
    func walkFarFromTheGraphKeepsItsFixes() {
        let points = [
            point(48.0000, 13.5000, at: 0),
            point(48.0004, 13.5000, at: 60),
            point(48.0008, 13.5000, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: straightGraph())

        #expect(result.points == points)
        #expect(result.legs.count == points.count - 1)
        #expect(result.matchedLegCount == 0)
        #expect(result.ambiguousLegs.isEmpty)
        #expect(result.matchedTrailName == nil)
        #expect(result.legs.map(\.trailNames) == [[], []])
        #expect(result.legs.allSatisfy { !$0.isBridged })
    }

    // MARK: - Fixes that never moved

    /// The points of a leg are timed by how far along it they are. Divided by a
    /// length of zero, that would put a NaN in a saved point's time and height.
    @Test("two identical fixes at one instant produce a finite standing route")
    func zeroIntervalDuplicateIsFinite() {
        let stationary = point(47.6300, 12.8610, at: 0)
        let points = [stationary, stationary]

        let result = TrailMatcher.match(points: points, graph: straightGraph())

        #expect(result.points.count == 2)
        #expect(result.points.allSatisfy(isFinite))
        #expect(result.points.allSatisfy { $0.timestamp == stationary.timestamp })
        #expect(result.points.allSatisfy { $0.latitude.isApproximatelyEqual(to: 47.6300, absoluteTolerance: 0.00001) })
        #expect(result.points.allSatisfy { $0.longitude.isApproximatelyEqual(to: 12.8610, absoluteTolerance: 0.00001) })
        #expect(result.legs.count == 1)
    }

    @Test("two identical fixes minutes apart stay at one place")
    func standingStillProducesNoMovement() {
        let points = [
            point(47.6300, 12.8610, at: 0),
            point(47.6300, 12.8610, at: 120),
        ]

        let result = TrailMatcher.match(points: points, graph: straightGraph())

        #expect(result.points.count == 2)
        #expect(result.points.allSatisfy(isFinite))
        #expect(result.points.allSatisfy { $0.elevation == 600 })
        #expect(result.points.first?.timestamp == points.first?.timestamp)
        #expect(result.points.last?.timestamp == points.last?.timestamp)
        #expect(!RouteReviewSection.pointsMoved(result.points, from: points))
    }
}
