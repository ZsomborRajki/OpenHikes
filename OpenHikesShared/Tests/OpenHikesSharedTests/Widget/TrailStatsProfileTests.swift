//
//  TrailStatsProfileTests.swift
//  OpenHikesSharedTests
//
//  The elevation profile the large Trail Stats widget draws: how a route's
//  heights become levels, and where the hiker's mark stands on them. The view
//  only places what this hands it.
//

import Foundation
@testable import OpenHikesShared
import RealModule
import Testing

@Suite("Trail stats profile")
struct TrailStatsProfileTests {
    @Test("heights become levels between the lowest and the highest")
    func levelsSpanTheRelief() throws {
        let profile = try #require(TrailStatsProfile(heights: [600, 800, 1000, 700]))
        #expect(profile.levels == [0, 0.5, 1, 0.25])
        #expect(profile.position == nil)
    }

    /// Scaled to its own ten metres, a level walk would fill the chart and
    /// read as a mountain.
    @Test("a nearly level route draws as nearly level")
    func gentleRouteStaysLow() throws {
        let profile = try #require(TrailStatsProfile(heights: [500, 510, 505]))
        #expect(profile.levels.max()?.isApproximatelyEqual(to: 0.1, absoluteTolerance: 1e-9) == true)
        #expect(profile.levels.min() == 0)
    }

    @Test("a route with no shape has no profile", arguments: [
        [], [640], [600, .nan, 700], [600, .infinity],
    ] as [[Double]])
    func noShapeNoProfile(heights: [Double]) {
        #expect(TrailStatsProfile(heights: heights) == nil)
    }

    @Test("the hiker's place is kept on the route")
    func positionIsClamped() throws {
        #expect(try #require(TrailStatsProfile(heights: [0, 200], position: 0.4)).position == 0.4)
        #expect(try #require(TrailStatsProfile(heights: [0, 200], position: 1.6)).position == 1)
        #expect(try #require(TrailStatsProfile(heights: [0, 200], position: -0.2)).position == 0)
        #expect(try #require(TrailStatsProfile(heights: [0, 200], position: .nan)).position == nil)
    }

    /// The mark has to stand on the line, between two of the heights the
    /// line is drawn through.
    @Test("a level between two heights is read off the line that joins them")
    func levelIsInterpolated() throws {
        let profile = try #require(TrailStatsProfile(heights: [0, 100, 200, 100, 0]))
        #expect(profile.level(at: 0) == 0)
        #expect(profile.level(at: 0.5) == 1)
        #expect(profile.level(at: 1) == 0)
        #expect(profile.level(at: 0.125).isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-9))
        #expect(profile.level(at: 0.875).isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-9))
        // Past either end is the end.
        #expect(profile.level(at: -3) == 0)
        #expect(profile.level(at: 7) == 0)
        #expect(profile.level(at: .nan) == 0)
    }

    @Test("a snapshot's profile carries the hiker's place along the route")
    func snapshotProfile() throws {
        var snapshot = SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Ridge Loop",
            tintHex: "#34C759FF",
            totalDistanceMeters: 10_000,
            polyline: [
                .init(latitude: 47.63, longitude: 12.86),
                .init(latitude: 47.64, longitude: 12.87),
            ],
            elevationProfileMeters: [600, 900, 700]
        )
        #expect(try #require(snapshot.statsProfile).position == nil)

        snapshot.liveFix = .init(
            coordinate: .init(latitude: 47.635, longitude: 12.865),
            distanceAlongRouteMeters: 2500,
            offRouteMeters: 5,
            timestamp: .now
        )
        #expect(try #require(snapshot.statsProfile).position == 0.25)

        snapshot.elevationProfileMeters = nil
        #expect(snapshot.statsProfile == nil)
    }
}
