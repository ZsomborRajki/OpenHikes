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

    /// What stands under a line has to stay under it at the line's highest,
    /// which is seldom at either end of the stretch asked about.
    @Test("the highest level over a stretch is at one of its ends or at a height between them")
    func highestLevelOverAStretch() throws {
        let profile = try #require(TrailStatsProfile(heights: [0, 100, 200, 100, 0]))
        // A summit between the two ends, which both stand under it.
        #expect(profile.highestLevel(over: 0.45...0.55) == 1)
        #expect(profile.level(at: 0.45) < 1)
        #expect(profile.level(at: 0.55) < 1)
        // On one slope, the higher end.
        #expect(profile.highestLevel(over: 0.05...0.125).isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-9))
        #expect(profile.highestLevel(over: 0.875...0.95).isApproximatelyEqual(to: 0.25, absoluteTolerance: 1e-9))
        // One place is its own level, and the whole route has its summit.
        #expect(profile.highestLevel(over: 0.25...0.25) == 0.5)
        #expect(profile.highestLevel(over: 0...1) == 1)
        // Past either end is the end.
        #expect(profile.highestLevel(over: -3 ... -1) == 0)
        #expect(profile.highestLevel(over: 0.75...9) == 0.5)
        #expect(profile.highestLevel(over: -Double.infinity ... Double.infinity) == 1)

        // A valley's highest is whichever end is higher: 0.2 on the way
        // down into it, against 0.1 on the way out.
        let valley = try #require(TrailStatsProfile(heights: [200, 0, 100]))
        #expect(valley.highestLevel(over: 0.4...0.6).isApproximatelyEqual(to: 0.2, absoluteTolerance: 1e-9))
        #expect(valley.highestLevel(over: 0.25...0.6).isApproximatelyEqual(to: 0.5, absoluteTolerance: 1e-9))

        // Across a pause the line steps from one piece's end to the next's.
        let lifted = try #require(TrailStatsProfile(heights: [1000, 1000, 1000, 1800, 1800], pauseIndices: [3]))
        #expect(lifted.highestLevel(over: 0.5...0.6) == 0)
        #expect(lifted.highestLevel(over: 0.55...0.7) == 1)
    }

    // MARK: A route a pause breaks

    @Test("a route nothing breaks is one piece")
    func unbrokenRouteIsOneRun() throws {
        #expect(try #require(TrailStatsProfile(heights: [600, 800, 1000])).runs == [0..<3])
    }

    /// A lift between two walks is not a climb the hiker made, so the line
    /// stops at its foot and starts again at its head.
    @Test("a pause cuts the profile into the pieces that were walked")
    func pauseCutsTheRuns() throws {
        let lifted = try #require(TrailStatsProfile(heights: [1000, 1000, 1000, 1800, 1800], pauseIndices: [3]))
        #expect(lifted.runs == [0..<3, 3..<5])

        let twice = try #require(TrailStatsProfile(heights: [1000, 1000, 1400, 1400, 1800], pauseIndices: [4, 2]))
        #expect(twice.runs == [0..<2, 2..<4, 4..<5])
    }

    /// A payload is read as it comes: an index that names no height, the
    /// first one, or one given twice breaks nothing.
    @Test("a pause that names no step between two heights is passed over")
    func strayPausesAreIgnored() throws {
        let profile = try #require(
            TrailStatsProfile(heights: [1000, 1200, 1400], pauseIndices: [0, -4, 3, 9, 2, 2])
        )
        #expect(profile.runs == [0..<2, 2..<3])
    }

    /// The mark's height between two heights is read off the line that
    /// joins them, and across a pause no line does.
    @Test("the hiker's mark never stands on a slope between two pieces")
    func levelDoesNotCrossAPause() throws {
        let profile = try #require(TrailStatsProfile(heights: [1000, 1000, 1000, 1800, 1800], pauseIndices: [3]))
        // Steps are a quarter apart, and the pause is between 0.5 and 0.75.
        #expect(profile.level(at: 0.5) == 0)
        #expect(profile.level(at: 0.55) == 0)
        #expect(profile.level(at: 0.7) == 1)
        #expect(profile.level(at: 0.75) == 1)
        // Without the pause the same place is part-way up the slope.
        let slope = try #require(TrailStatsProfile(heights: [1000, 1000, 1000, 1800, 1800]))
        #expect(slope.level(at: 0.55).isApproximatelyEqual(to: 0.2, absoluteTolerance: 1e-9))
    }

    @Test("a snapshot's profile is cut where its payload names a pause")
    func snapshotProfileCarriesThePauses() throws {
        let snapshot = SharedTrailSnapshot(
            hikeID: UUID(),
            title: "Gondola",
            tintHex: "#34C759FF",
            totalDistanceMeters: 2000,
            polyline: [
                .init(latitude: 47.63, longitude: 12.86),
                .init(latitude: 47.64, longitude: 12.87),
            ],
            elevationProfileMeters: [1000, 1000, 1800, 1800],
            elevationProfilePauseIndices: [2]
        )
        #expect(try #require(snapshot.statsProfile).runs == [0..<2, 2..<4])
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
