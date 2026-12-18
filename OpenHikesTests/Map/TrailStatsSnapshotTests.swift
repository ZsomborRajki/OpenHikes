//
//  TrailStatsSnapshotTests.swift
//  OpenHikesTests
//
//  What the app adds to the trail's payload for the Trail Stats widget: the
//  shape of the route's climb, sampled once beside the totals it already
//  carried. The widget draws what it is handed, so a profile that is wrong
//  here is wrong on the Home Screen with nothing to say so.
//
//  Every store operation inherits SharedStore's task-local temporary root.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
@testable import OpenHikesShared
import RealModule
import SwiftData
import Testing

@Suite("Trail stats snapshot", .timeLimit(.minutes(1)))
struct TrailStatsSnapshotTests {
    /// Ten kilometres that rise 200 m and then another 1000 m.
    private static let route = WalkTimeLeftDirectionTests.route
    private static let profile = RouteProfile(route: route)

    private let input: HikeRouteInput

    init() throws {
        let context = ModelContext(try Fixture.modelContainer())
        input = HikeRouteInput(hike: Fixture.hike(in: context, title: "Summit Path", route: Self.route))
    }

    // MARK: The sampler

    @Test("the profile is the route's heights at even steps, end to end")
    func profileSpansTheRoute() {
        let heights = BackgroundTrailTracker.SnapshotElevation(Self.profile).profileMeters

        #expect(heights.count == BackgroundTrailTracker.SnapshotElevation.profileSampleCount)
        #expect(heights.first == 1000)
        #expect(heights.last == 2200)
        // The route only ever climbs, so its samples do too.
        #expect(zip(heights, heights.dropFirst()).allSatisfy { $0 <= $1 })
        // Four fifths of the way along is where the steep part begins.
        let knee = BackgroundTrailTracker.SnapshotElevation.profileMeters(of: Self.profile, count: 6)
        #expect(knee.count == 6)
        #expect(knee.dropFirst(4).first?.isApproximatelyEqual(to: 1200, absoluteTolerance: 5) == true)
    }

    @Test("the totals beside the profile are the route's own")
    func totalsAreCarried() {
        let elevation = BackgroundTrailTracker.SnapshotElevation(Self.profile)
        #expect(elevation.summary.lowMeters == Self.profile.elevation.lowMeters)
        #expect(elevation.summary.highMeters == Self.profile.elevation.highMeters)
        #expect(elevation.summary.gainMeters == Self.profile.elevation.gainMeters)
        #expect(elevation.summary.lossMeters == Self.profile.elevation.lossMeters)
    }

    @Test("a route with no heights has no profile")
    func noHeightsNoProfile() throws {
        let flat = Self.route.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        let context = ModelContext(try Fixture.modelContainer())
        let elevation = BackgroundTrailTracker.SnapshotElevation(RouteProfile(route: flat))
        #expect(elevation.profileMeters.isEmpty)
        // And the payload says so with no field, not with an empty one.
        let level = HikeRouteInput(hike: Fixture.hike(in: context, title: "Towpath", route: flat))
        let snapshot = BackgroundTrailTracker.buildSnapshot(from: level, elevation: elevation, liveFix: nil)
        #expect(snapshot != nil)
        #expect(snapshot?.elevationProfileMeters == nil)
    }

    @Test("a route with no length, or too few samples asked for, has no profile")
    func noLengthNoProfile() {
        let point = RouteProfile(route: Array(Self.route.prefix(1)))
        #expect(BackgroundTrailTracker.SnapshotElevation(point).profileMeters.isEmpty)
        #expect(BackgroundTrailTracker.SnapshotElevation.profileMeters(of: Self.profile, count: 1).isEmpty)
    }

    // MARK: The payload

    @Test("a built snapshot carries the profile")
    func builtSnapshotCarriesTheProfile() async throws {
        let snapshot = try #require(await BackgroundTrailTracker.buildSnapshotOffMain(from: input, liveFix: nil))
        let heights = try #require(snapshot.elevationProfileMeters)
        #expect(heights == BackgroundTrailTracker.SnapshotElevation(Self.profile).profileMeters)
        #expect(snapshot.statsProfile != nil)
    }

    /// A trail stored by a build from before the profile existed is rebuilt
    /// only when the selection changes, so the live feed fills it in.
    @Test("a live fix gives a stored trail the profile it was written without")
    func liveFixBackfillsTheProfile() async throws {
        try await withStore {
            let writer = BackgroundTrailTracker.SnapshotWriter(
                generation: BackgroundTrailTracker.SelectionGeneration(),
                widgetReload: TrailWidgetReload(reload: { /* The suite never requests a timeline reload. */ })
            )
            var stored = try #require(await BackgroundTrailTracker.buildSnapshotOffMain(from: input, liveFix: nil))
            stored.elevationProfileMeters = nil
            #expect(await writer.save(stored, ifCurrent: 0))

            let elevation = BackgroundTrailTracker.SnapshotElevation(Self.profile)
            let write = await writer.applyLiveFix(nil, input: input, elevation: elevation, walk: nil, ifCurrent: 0)

            #expect(try #require(write).isNewTrail == false)
            #expect(SharedStore.load()?.elevationProfileMeters == elevation.profileMeters)
        }
    }

    private func withStore(_ body: () async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("trail-stats-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await SharedStore.$containerOverride.withValue(SharedStore.ContainerOverride { root }, operation: body)
    }
}
