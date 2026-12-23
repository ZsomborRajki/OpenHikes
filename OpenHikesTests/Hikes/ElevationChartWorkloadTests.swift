//
//  ElevationChartWorkloadTests.swift
//  OpenHikesTests
//
//  The two bounds on what the elevation chart costs: how many samples its plot
//  is given, and the equality that lets a pass be skipped. A pass lays out two
//  marks a sample, and a third in the map's colours. Two took about 70 ms for
//  every 1,000 samples, through `ImageRenderer` on a simulator. A frame is 16.
//
//  Between them, what thinning must not lose. `RouteProfile` has the reasons.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftUI
import Testing

@Suite("Elevation chart workload")
struct ElevationChartWorkloadTests {
    /// Five hours at 1 Hz.
    static let longRoute: [RouteCoordinate] = (0..<18_000).map { step -> RouteCoordinate in
        let t = Double(step)
        return RouteCoordinate(
            latitude: 47.63 + t * 1e-5,
            longitude: 12.86 + t * 5e-6,
            elevation: 600 + 300 * sin(t / 2000) + 20 * sin(t / 37),
            timestamp: Date(timeIntervalSince1970: 1_750_000_000 + t)
        )
    }

    /// `RouteProfile.plottedSampleBudget`, written out so that raising it fails
    /// here.
    static let plottedSampleBudget = 500

    @Test("a long track's chart stays inside a drawable budget")
    func longTrackIsDownsampledForDrawing() {
        let profile = RouteProfile(route: Self.longRoute)
        #expect(
            profile.samples.count <= Self.plottedSampleBudget,
            "the chart plots 2 marks per sample, and lays them all out on every pass of its plot"
        )
    }

    @Test("a short track is plotted in full")
    func shortTrackIsUntouched() {
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        #expect(profile.samples.count == Fixture.ridgeRoute.count)
    }

    // MARK: What any downsampling has to preserve

    @Test("the plotted samples still carry the route's high and low points")
    func extremesSurviveInThePlottedSamples() throws {
        let profile = RouteProfile(route: Self.longRoute)
        let trueElevations = Self.longRoute.compactMap(\.elevation)
        let trueLow = try #require(trueElevations.min())
        let trueHigh = try #require(trueElevations.max())
        let range = try #require(profile.elevationRange)

        #expect(range.lowerBound.isApproximatelyEqual(to: trueLow, absoluteTolerance: 1))
        #expect(range.upperBound.isApproximatelyEqual(to: trueHigh, absoluteTolerance: 1))
    }

    /// Every comparison against a NaN is false, so a bucket that began with one
    /// would keep it and lose the summit. A hike stored before `GPXImport`
    /// refused a non-finite `<ele>`, or synced from an older build, can hold
    /// one.
    @Test("a non-finite height does not cost its bucket the summit")
    func nonFiniteHeightsDoNotDisplaceExtremes() throws {
        // Every 500th point, which puts one at or near the head of a bucket
        // whichever way the interior divides.
        var poisoned = Self.longRoute
        for index in stride(from: 0, to: poisoned.count, by: 500) {
            poisoned[index].elevation = index.isMultiple(of: 1000) ? .nan : .infinity
        }
        let profile = RouteProfile(route: poisoned)
        let trueElevations = poisoned.compactMap(\.elevation).filter(\.isFinite)
        let trueLow = try #require(trueElevations.min())
        let trueHigh = try #require(trueElevations.max())

        // Bound first: a key path handed to `allSatisfy` reads as throwing
        // inside an `#expect` expansion.
        let everySampleIsFinite = profile.samples.allSatisfy(\.elevation.isFinite)
        #expect(everySampleIsFinite, "none of them reach the chart")
        let range = try #require(profile.elevationRange)
        #expect(range.lowerBound.isApproximatelyEqual(to: trueLow, absoluteTolerance: 1))
        #expect(
            range.upperBound.isApproximatelyEqual(to: trueHigh, absoluteTolerance: 1),
            "the summit is still in the series the axis is built from"
        )
    }

    /// `nan != nan`, so one such sample would make a chart unequal to itself,
    /// and its body would run on every pass.
    @Test("the chart's equality holds for a hike that carried a non-finite height")
    func equalityHoldsForARouteWithNonFiniteHeights() {
        let tracker = TrackerState()
        let route = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, elevation: 600),
            RouteCoordinate(latitude: 47.64, longitude: 12.86, elevation: .nan),
            RouteCoordinate(latitude: 47.65, longitude: 12.86, elevation: 700),
        ]
        let profile = RouteProfile(route: route)
        let first = ElevationChartView(profile: profile, tint: .green, tracker: tracker) { _ in /* no-op */ }
        let second = ElevationChartView(
            profile: RouteProfile(route: route),
            tint: .green,
            tracker: tracker
        ) { _ in /* no-op */ }

        #expect(first == second, "an identical chart must compare equal, or the body is rebuilt for nothing")
    }

    /// The x-scale ends at the last plotted sample, and the hiker's position is
    /// placed by `profile.distances`, which covers the whole route.
    @Test("the last plotted sample reaches the end of the route")
    func lastSampleReachesTheEnd() throws {
        let profile = RouteProfile(route: Self.longRoute)
        let totalDistance = try #require(profile.distances.last)
        let lastPlotted = try #require(profile.samples.last).distanceMeters
        #expect(lastPlotted.isApproximatelyEqual(to: totalDistance, absoluteTolerance: 1))
    }

    @Test("the first plotted sample starts at the beginning of the route")
    func firstSampleStartsAtZero() throws {
        let profile = RouteProfile(route: Self.longRoute)
        #expect(try #require(profile.samples.first).distanceMeters == 0)
    }

    /// Charts plots in the order given; an out-of-order sample draws a line
    /// back across the trail.
    @Test("plotted samples ascend by distance")
    func plottedSamplesAscend() {
        let profile = RouteProfile(route: Self.longRoute)
        for (previous, next) in zip(profile.samples, profile.samples.dropFirst()) {
            #expect(next.distanceMeters > previous.distanceMeters)
        }
    }

    @Test("every distance along the route still resolves to a plotted sample")
    func scrubbingResolvesEverywhere() throws {
        let profile = RouteProfile(route: Self.longRoute)
        let total = try #require(profile.distances.last)
        for fraction in stride(from: 0.0, through: 1.0, by: 0.05) {
            let sample = try #require(profile.sample(atDistance: total * fraction))
            #expect(sample.distanceMeters >= 0)
            #expect(sample.distanceMeters <= total + 1)
        }
    }

    // MARK: Identity

    /// `ForEach` diffs the samples by it: see `ElevationSample`.
    @Test("a sample's identity is stable across rebuilds of the same route")
    func sampleIdentityIsStable() {
        let first = RouteProfile(route: Fixture.ridgeRoute)
        let second = RouteProfile(route: Fixture.ridgeRoute)
        #expect(first.samples.map(\.id) == second.samples.map(\.id))
    }

    // MARK: The view's own equality

    @Test("equality distinguishes two different trails of the same length")
    func equalityCatchesADifferentProfile() {
        let tracker = TrackerState()
        let alpine = Fixture.ridgeRoute.map { coord in
            RouteCoordinate(
                latitude: coord.latitude + 10,
                longitude: coord.longitude + 10,
                elevation: (coord.elevation ?? 0) + 500
            )
        }
        let a = ElevationChartView(
            profile: RouteProfile(route: Fixture.ridgeRoute),
            tint: .green,
            tracker: tracker
        ) { _ in /* no-op */ }
        let b = ElevationChartView(
            profile: RouteProfile(route: alpine),
            tint: .green,
            tracker: tracker
        ) { _ in /* no-op */ }
        #expect(a != b, "same number of points, entirely different trail")
    }

    /// The tracker reaches the chart through Observation, never through this.
    @Test("equality ignores the tracker, and catches tint and length")
    func equalityIgnoresTheTracker() {
        let tracker = TrackerState()
        let profile = RouteProfile(route: Fixture.ridgeRoute)
        let base = ElevationChartView(profile: profile, tint: .green, tracker: tracker) { _ in /* no-op */ }

        tracker.trackerDistance = 500
        tracker.liveTrackerDistance = 250
        #expect(base == ElevationChartView(profile: profile, tint: .green, tracker: tracker) { _ in /* no-op */ })

        #expect(base != ElevationChartView(profile: profile, tint: .red, tracker: tracker) { _ in /* no-op */ })
        #expect(base != ElevationChartView(
            profile: RouteProfile(route: Array(Fixture.ridgeRoute.dropLast())),
            tint: .green,
            tracker: tracker
        ) { _ in /* no-op */ })
    }
}
