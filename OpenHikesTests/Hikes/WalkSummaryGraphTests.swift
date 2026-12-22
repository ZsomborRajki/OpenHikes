//
//  WalkSummaryGraphTests.swift
//  OpenHikesTests
//
//  What a walk's summary leads with: the trail's profile with the walk's
//  stretches on it, the bar where there is no profile to draw, and the
//  graph's room kept while the line is read.
//
//  The stretches are metres along the line the walk was walked along. Drawn
//  along another, they would colour a climb nobody hiked, so a trail edited
//  since is drawn with nothing hiked and its tracker at the trailhead.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Walk summary graph")
struct WalkSummaryGraphTests {
    private static func route(heights: [Double?]) -> [RouteCoordinate] {
        heights.enumerated().map { index, height in
            RouteCoordinate(latitude: 47 + Double(index) * 0.004, longitude: 12, elevation: height)
        }
    }

    private static let climb = route(heights: [600, 700, 800, 900])
    private static let level = route(heights: [nil, nil, nil, nil])

    /// A walk over the first half of `route`.
    ///
    /// - Parameter isAlongTheLine: Whether the walk names the hike's line as
    ///   the one it was walked along, or one the hike had before an edit.
    private func walk(
        in context: ModelContext,
        route: [RouteCoordinate] = Self.climb,
        isAlongTheLine: Bool = true,
        furthestMeters: Double? = nil
    ) -> HikeWalk {
        let hike = Fixture.hike(in: context) { $0.replaceRoute(with: route) }
        let length = RouteProfile(route: hike.route).totalDistanceMeters
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: Date(timeIntervalSince1970: 0),
            endedAt: Date(timeIntervalSince1970: 3600),
            activeSeconds: 3600,
            coveredIntervals: [0, length / 2],
            furthestDistanceMeters: furthestMeters ?? length / 2,
            routeDistanceMeters: length,
            endReason: .ended,
            routeRevision: isAlongTheLine ? TrailWalkRecord.routeRevision(of: hike.route) : "the line before an edit"
        )
        context.insert(walk)
        walk.hike = hike
        return walk
    }

    /// The hike's line, read as its screens read it.
    private func shownLine(of walk: HikeWalk) async throws -> ShownLine {
        let selection = ShownLineTests.selection()
        let line = ShownLine()
        line.show(try #require(walk.hike), selection: selection.lines, followedBy: selection.watch)
        await line.landing?.value
        return line
    }

    private func preparedTrail(of walk: HikeWalk, on line: ShownLine) async throws -> WalkSummaryTrail {
        try await WalkSummaryTrail.prepare(along: WalkSummaryRouteKey(walk: walk, line: line))
    }

    @Test("a trail with heights is drawn with the walk's stretches on it")
    func aTrailWithHeightsIsDrawn() async throws {
        let walk = walk(in: try Fixture.modelContext())
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)

        guard case let .profile(profile, coverage) = ElevationGraph(walk: walk, line: line, trail: trail) else {
            Issue.record("a prepared trail with heights should be drawn as a graph")
            return
        }
        #expect(profile.totalDistanceMeters == trail.profile.totalDistanceMeters)
        #expect(coverage?.ranges == walk.coverage.ranges)
        #expect(!walk.coverage.ranges.isEmpty)
    }

    @Test("a trail edited since the walk is drawn with nothing hiked, and its tracker at the trailhead")
    func anEditedTrailShowsNothingHiked() async throws {
        let walk = walk(in: try Fixture.modelContext(), isAlongTheLine: false)
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)

        guard case let .profile(_, coverage) = ElevationGraph(walk: walk, line: line, trail: trail) else {
            Issue.record("the trail still has a profile to draw")
            return
        }
        #expect(coverage?.ranges.isEmpty == true)
        #expect(trail.trackerStart(of: walk, on: line) == 0)
    }

    @Test("the tracker starts at the furthest point the walk reached, held to the line")
    func theTrackerStartsWhereTheWalkGotTo() async throws {
        let context = try Fixture.modelContext()
        let walk = walk(in: context)
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)
        #expect(trail.trackerStart(of: walk, on: line) == walk.furthestDistanceMeters)
        #expect(walk.furthestDistanceMeters > 0)

        let beyond = self.walk(in: context, furthestMeters: 1_000_000)
        let beyondLine = try await shownLine(of: beyond)
        let beyondTrail = try await preparedTrail(of: beyond, on: beyondLine)
        #expect(beyondTrail.trackerStart(of: beyond, on: beyondLine) == beyondTrail.profile.totalDistanceMeters)
    }

    @Test("a trail with no heights gets the bar")
    func noHeightsGetTheBar() async throws {
        let walk = walk(in: try Fixture.modelContext(), route: Self.level)
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)

        guard case .absent = ElevationGraph(walk: walk, line: line, trail: trail) else {
            Issue.record("there is no profile to draw without heights")
            return
        }
    }

    @Test("a walk whose hike has gone gets the bar")
    func noHikeGetsTheBar() throws {
        let walk = walk(in: try Fixture.modelContext())
        walk.hike = nil

        guard case .absent = ElevationGraph(walk: walk, line: ShownLine(), trail: nil) else {
            Issue.record("a walk with no hike has no line coming")
            return
        }
    }

    @Test("the graph's room is kept until the line is read and measured")
    func theGraphsRoomIsKeptWhileTheLineIsRead() async throws {
        let walk = walk(in: try Fixture.modelContext())

        guard case .pending = ElevationGraph(walk: walk, line: ShownLine(), trail: nil) else {
            Issue.record("a line nobody has read yet is still coming")
            return
        }
        let line = try await shownLine(of: walk)
        guard case .pending = ElevationGraph(walk: walk, line: line, trail: nil) else {
            Issue.record("a line that has landed is still to be measured")
            return
        }
    }

    @Test("a trail prepared from a line since replaced is not drawn")
    func anOutdatedTrailIsNotDrawn() async throws {
        let walk = walk(in: try Fixture.modelContext())
        let hike = try #require(walk.hike)
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)

        hike.replaceRoute(with: hike.route.reversed())
        await settleDelegateHop(until: "the new line has landed") { line.isSettled }

        guard case .pending = ElevationGraph(walk: walk, line: line, trail: trail) else {
            Issue.record("the old line's profile must not be drawn as the new line's")
            return
        }
    }
}
