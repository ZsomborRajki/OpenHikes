//
//  LibraryTotalsRouteEditTests.swift
//  OpenHikesTests
//
//  What *Edit Route* does to the library's totals (#912).
//
//  A hike's line can be redrawn in *Edit Route* under walks already made
//  along it, and those walks are kept as history — but what one of them climbed was a fact about
//  the line it walked, which the trail no longer draws. So a walk along a line
//  its trail has been redrawn from since keeps its outing, its distance and
//  its time, adds no climb, and is never the Highest or Steepest record: the
//  new line's figures would be a claim about a walk nobody made.
//
//  This is the issue's own probe, run through the real save and the real
//  sweep rather than through hand-built facts, because the defect lived in
//  the join between the two: each was right on its own.
//
//  A recording turned round is the other join. *Edit Route* takes the stamps
//  off the line it reverses, so the hike has no clock of its own, and the
//  walk the recording wrote of itself is never an outing. Between them the
//  recording was in no figure and no row of the History. It counts by the
//  clock that walk keeps.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import Testing

@MainActor
@Suite("Library totals after Edit Route")
struct LibraryTotalsRouteEditTests {
    private enum Line {
        static let longitude: Double = 12.86
        static let start: Double = 47.63
        static let middle: Double = 47.65
        /// Where the redrawn trail goes on to.
        static let end: Double = 47.67
    }

    private enum Heights {
        static let original: [Double] = [600, 700]
        static let originalClimb: Double = 100
        static let originalTop: Double = 700
        static let redrawn: [Double] = [600, 1100, 1600]
    }

    /// A day in the year being summed.
    private static let walkedAt = Date(timeIntervalSince1970: 1_790_000_000)
    private static let hour: TimeInterval = 3600

    private static func draft(_ latitudes: [Double]) -> TrailDraft {
        let draft = TrailDraft()
        for latitude in latitudes {
            draft.append(CLLocationCoordinate2D(latitude: latitude, longitude: Line.longitude))
        }
        return draft
    }

    /// Heights read for exactly `draft`'s line, as the maker would have them.
    private static func heights(for draft: TrailDraft, of meters: [Double]) -> RouteHeightSamples {
        let route = draft.routeCoordinates
        return RouteHeightSamples(
            routePointCount: route.count,
            indexes: Array(route.indices),
            coordinates: route,
            heights: meters
        )
    }

    private static func totals(in container: ModelContainer) async throws -> LibraryTotals {
        let read = try await LibraryTotalsSweep.read(from: container)
        return LibraryTotals(hikes: read.hikes, walks: read.walks, asOf: walkedAt)
    }

    /// The whole of one walk along `hike` as it is drawn now.
    private static func walk(along hike: Hike) -> HikeWalk {
        HikeWalk(
            hikeID: hike.id,
            startedAt: walkedAt,
            endedAt: walkedAt.addingTimeInterval(hour),
            activeSeconds: hour,
            coveredIntervals: [0, hike.distanceMeters],
            furthestDistanceMeters: hike.distanceMeters,
            routeDistanceMeters: hike.distanceMeters,
            endReason: .ended,
            routeRevision: TrailWalkRecord.routeRevision(of: hike.route)
        )
    }

    @Test("a walk along the line a trail was redrawn from keeps its distance and loses its climb")
    func redrawnTrailWithholdsTheWalksClimb() async throws {
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let original = Self.draft([Line.start, Line.middle])
        let hike = try #require(
            TrailDraftSave.hike(
                from: original,
                named: "Audit trail",
                into: context,
                heights: Self.heights(for: original, of: Heights.original)
            ).hike
        )
        let walk = Self.walk(along: hike)
        context.insert(walk)
        walk.hike = hike
        try context.save()

        let before = try await Self.totals(in: container)
        #expect(before.allTime.climbMeters.isApproximatelyEqual(to: Heights.originalClimb, absoluteTolerance: 1e-6))
        #expect(before.highest?.outing.highestMeters == Heights.originalTop)
        #expect(before.steepest?.outing.hikeID == hike.id)
        #expect(before.allTime.outingsWithoutClimb == 0)

        let redrawn = Self.draft([Line.start, Line.middle, Line.end])
        let line = Self.heights(for: redrawn, of: Heights.redrawn).interpolating(redrawn.routeCoordinates)
        #expect(Fixture.redraw(hike, as: line, in: context))
        let current = TrailWalkRecord.routeRevision(of: hike.route)
        #expect(!walk.isAlong(revision: current), "the walk was along the line the trail used to draw")

        let after = try await Self.totals(in: container)
        #expect(after.allTime.outings == 1, "the walk still happened")
        #expect(after.allTime.distanceMeters == before.allTime.distanceMeters)
        #expect(after.allTime.movingSeconds == Self.hour)
        #expect(after.allTime.climbMeters == 0, "not the redrawn line's climb")
        #expect(after.allTime.outingsWithoutClimb == 1)
        #expect(after.longest?.outing.hikeID == hike.id)
        #expect(after.highest == nil, "not the redrawn line's top")
        #expect(after.steepest == nil)
    }

    /// Ten minutes north along the meridian, a point a minute.
    private static let recordedRoute: [RouteCoordinate] = (0...10).map { index in
        RouteCoordinate(
            latitude: Line.start + Double(index) * 0.001,
            longitude: Line.longitude,
            timestamp: walkedAt.addingTimeInterval(Double(index) * 60)
        )
    }

    /// A recording as Stop saves one: the line with its stamps, and the
    /// walk it writes of itself.
    private static func recording(in context: ModelContext) throws -> (hike: Hike, walk: HikeWalk) {
        let hike = Fixture.hike(in: context, title: "Recorded", route: recordedRoute)
        let walk = try #require(
            HikeWalk.recorded(
                hikeID: hike.id,
                startedAt: walkedAt,
                endedAt: walkedAt.addingTimeInterval(600),
                activeSeconds: 540,
                routeLengthMeters: hike.distanceMeters,
                route: recordedRoute
            )
        )
        context.insert(walk)
        walk.hike = hike
        try context.save()
        return (hike, walk)
    }

    @Test("a recording turned round in Edit Route still counts once, as the hike, by the clock its walk keeps")
    func aReversedRecordingStillCounts() async throws {
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let (hike, walk) = try Self.recording(in: context)
        let before = try await Self.totals(in: container)
        #expect(before.allTime.outings == 1)

        let session = RouteTrimSession()
        session.routing = RouteReroute.Services(router: nil)
        await session.load(RouteEditSources.reading(hike, drawn: hike.route, in: container))
        await session.reverse()
        #expect(await session.save(to: RouteTrimSession.Destination(hike: hike, context: context) { hike.route }))
        let stamped = hike.route.contains { $0.timestamp != nil }
        #expect(!stamped, "precondition: a line turned round loses its clock")
        #expect(walk.endReason == .recorded)

        let read = try await LibraryTotalsSweep.read(from: container)
        let facts = try #require(read.hikes.first)
        #expect(facts.clock == DateInterval(start: walk.startedAt, end: walk.endedAt))
        #expect(facts.footprint != nil, "weighed against a walk over the ground of its whole line")

        let after = LibraryTotals(hikes: read.hikes, walks: read.walks, asOf: Self.walkedAt)
        #expect(after.allTime.outings == 1, "once: the hike, and not its own walk as well")
        #expect(after.allTime.distanceMeters == before.allTime.distanceMeters)
        #expect(after.allTime.movingSeconds == walk.activeSeconds)

        let history = LibraryHistory(hikes: read.hikes, walks: read.walks, asOf: Self.walkedAt, calendar: .current)
        let entry = try #require(history.months.first?.entries.first)
        #expect(history.months.map(\.entries.count) == [1])
        #expect(entry.hikeID == hike.id)
        #expect(entry.walk == nil, "the row opens the hike")
        #expect(entry.date == walk.startedAt)
        #expect(entry.seconds == walk.activeSeconds)
    }

    @Test("a line with no clock and no recording's walk is still nobody's walk")
    func aClocklessLineWithNoRecordingIsNotCounted() async throws {
        let container = try Fixture.modelContainer()
        let context = ModelContext(container)
        let drawn = Self.recordedRoute.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        let hike = Fixture.hike(in: context, title: "Drawn", route: drawn)
        let followed = Self.walk(along: hike)
        context.insert(followed)
        followed.hike = hike
        try context.save()

        let read = try await LibraryTotalsSweep.read(from: container)
        #expect(read.hikes.first?.clock == nil, "a followed walk is its own outing, and lends its trail no clock")
        let totals = LibraryTotals(hikes: read.hikes, walks: read.walks, asOf: Self.walkedAt)
        #expect(totals.allTime.outings == 1)
    }
}
