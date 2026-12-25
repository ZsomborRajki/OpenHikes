//
//  WalkSummaryStretchKeyTests.swift
//  OpenHikesTests
//
//  What drawing a walk's stretches on the map is keyed on: the trail the
//  summary has prepared, and the walk as it stands.
//
//  The walk's half is the one that was missing. *Edit Route* rewrites a
//  recording's walk with its line, and over iCloud the line can land first.
//  The summary then drew nothing, rightly, and went on drawing nothing when
//  the walk caught up: its work was keyed on the line, which had not moved.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Walk summary stretch key")
struct WalkSummaryStretchKeyTests {
    private static let route: [RouteCoordinate] = [600.0, 700, 800, 900].enumerated().map { index, height in
        RouteCoordinate(latitude: 47 + Double(index) * 0.004, longitude: 12, elevation: height)
    }

    /// A walk over the first half of the route.
    ///
    /// - Parameter isAlongTheLine: Whether the walk names the hike's line as
    ///   the one it was walked along, or one the hike had before an edit.
    private func walk(in context: ModelContext, isAlongTheLine: Bool = true) -> HikeWalk {
        let hike = Fixture.hike(in: context, route: Self.route)
        let walk = Fixture.walk(of: hike, from: Date(timeIntervalSince1970: 0), seconds: 3600, alongItsLine: true)
        if !isAlongTheLine { walk.routeRevision = "the line before an edit" }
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

    @Test("nothing is drawn along a trail that is not prepared yet")
    func anUnpreparedTrailDrawsNothing() async throws {
        let walk = walk(in: try Fixture.modelContext())
        let line = try await shownLine(of: walk)

        let key = WalkSummaryStretchKey(walk: walk, line: line, trail: nil)
        #expect(key.trailRevision == nil)
        #expect(!key.isAlongTrail)
        #expect(key.ranges == walk.coverage.ranges)
    }

    @Test("a prepared trail the walk is along names its line and the walk's stretches")
    func aPreparedTrailNamesItsLine() async throws {
        let walk = walk(in: try Fixture.modelContext())
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)

        let key = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        #expect(key.trailRevision == trail.revision)
        #expect(key.isAlongTrail)
        #expect(!key.ranges.isEmpty)
        #expect(key != WalkSummaryStretchKey(walk: walk, line: line, trail: nil))
    }

    @Test("a walk that catches up with its edited line is a new key, so its stretches are drawn")
    func aWalkCatchingUpWithItsLineIsANewKey() async throws {
        // The line landed first: the walk still names the one before it.
        let walk = walk(in: try Fixture.modelContext(), isAlongTheLine: false)
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)
        let before = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        #expect(!before.isAlongTrail)

        // The walk arrives, rewritten along the new line. The line on
        // screen and the trail prepared from it are the ones they were.
        walk.routeRevision = trail.revision
        let after = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        #expect(after.isAlongTrail)
        #expect(after != before)
        #expect(after.trailRevision == before.trailRevision)
    }

    @Test("a line that is owed has nothing to draw, and is a new key once the same line has been read")
    func anOwedLineIsAKeyOfItsOwn() async throws {
        let context = try Fixture.modelContext()
        let walk = walk(in: context)
        let hike = try #require(walk.hike)
        try context.save()
        let fetch = FailingLineFetch(failing: [])
        let selection = ShownLineTests.selection(fetch: fetch.fetch)
        _ = selection.lines.read(of: hike)
        selection.watch.follow(hike, since: .now)
        let line = ShownLine()
        line.show(hike, selection: selection.lines, followedBy: selection.watch)
        await line.landing?.value
        let trail = try await preparedTrail(of: walk, on: line)
        let read = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        try #require(read.canDraw)

        fetch.fail(true)
        selection.lines.refresh()
        await settleDelegateHop(until: "the look has failed") {
            line.isOwed && selection.lines.refreshing == nil
        }
        let owed = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        #expect(!owed.canDraw)
        #expect(owed != read)
        #expect(owed.isAlongTrail, "the trail has not changed since the walk")

        fetch.fail(false)
        selection.lines.refresh()
        await settleDelegateHop(until: "the line has been read") { !line.isOwed }
        #expect(WalkSummaryStretchKey(walk: walk, line: line, trail: trail) == read)
    }

    @Test("a walk whose stretches were rewritten is a new key")
    func rewrittenStretchesAreANewKey() async throws {
        let walk = walk(in: try Fixture.modelContext())
        let line = try await shownLine(of: walk)
        let trail = try await preparedTrail(of: walk, on: line)
        let before = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)

        walk.coveredIntervals = [0, walk.routeDistanceMeters]
        let after = WalkSummaryStretchKey(walk: walk, line: line, trail: trail)
        #expect(after != before)
        #expect(after.isAlongTrail)
    }
}
