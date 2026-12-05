//
//  RouteReviewJoinTests.swift
//  OpenHikesTests
//
//  Where a stretch drawn on the trail meets one saved as its fixes, the fix
//  they meet at has two places: on the trail, where the matcher moved it for
//  the one, and where it was recorded, for the other. Stop saves each
//  stretch at its default, so a confident stretch beside an ambiguous one or
//  a gap nothing bridged is that meeting, at both ends. The line Stop saves,
//  the pieces it keeps of it and the line *Edit Route* puts together again
//  each write the fix once (#1969).
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Where a matched stretch meets one saved as its fixes")
struct RouteReviewJoinTests {
    private static let start = Date(timeIntervalSince1970: 1_750_000_000)

    private static func fix(_ latitude: Double, _ longitude: Double, at seconds: TimeInterval) -> RecordingPoint {
        RecordingPoint(
            latitude: latitude,
            longitude: longitude,
            timestamp: start.addingTimeInterval(seconds),
            horizontalAccuracy: 5,
            elevation: 600
        )
    }

    /// Named ways through `nodes`, each a trail.
    private static func graph(
        nodes: [(id: Int64, latitude: Double, longitude: Double)],
        ways: [(id: Int64, nodes: [Int64], name: String)]
    ) -> TrailGraph {
        let graphNodes = nodes.map { node in
            TrailGraphNode(
                id: node.id,
                coordinate: CLLocationCoordinate2D(latitude: node.latitude, longitude: node.longitude)
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: graphNodes.map { ($0.id, $0) })
        var edges: [TrailGraphEdge] = []
        for way in ways {
            for (index, pair) in zip(way.nodes, way.nodes.dropFirst()).enumerated() {
                guard let from = byID[pair.0], let to = byID[pair.1] else { continue }
                edges.append(TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: way.id, segmentIndex: index),
                    fromNodeID: from.id,
                    toNodeID: to.id,
                    lengthMeters: RouteGeometry.distanceMeters(from: from.coordinate, to: to.coordinate),
                    name: way.name,
                    hikingRouteName: nil,
                    sacScale: nil,
                    trailVisibility: nil,
                    access: nil,
                    surface: nil
                ))
            }
        }
        return TrailGraph(nodes: graphNodes, edges: edges)
    }

    /// Two trails a kilometre apart that no way joins, walked one after the
    /// other with a quarter of an hour of nothing between: confident on the
    /// trail either side, and a gap nothing could bridge in the middle.
    private static func unbridgedGap() -> (points: [RecordingPoint], graph: TrailGraph) {
        let graph = graph(
            nodes: [(1, 47.6300, 12.8600), (2, 47.6306, 12.8600), (3, 47.6400, 12.8600), (4, 47.6406, 12.8600)],
            ways: [(10, [1, 2], "Ridge Path"), (11, [3, 4], "Valley Path")]
        )
        // About 7.5 m east of the trail, where the matcher moves it from.
        let walked = 12.86010
        let points = [
            fix(47.6300, walked, at: 0),
            fix(47.6302, walked, at: 10),
            fix(47.6304, walked, at: 20),
            fix(47.6400, walked, at: 920),
            fix(47.6402, walked, at: 930),
            fix(47.6404, walked, at: 940),
        ]
        return (points, graph)
    }

    /// A trail in from the west that splits into two of the same length and
    /// joins again further east, walked with a long minute of nothing across
    /// the split: confident on the trail either side, and the split one the
    /// matcher cannot decide.
    private static func ambiguousSplit() -> (points: [RecordingPoint], graph: TrailGraph) {
        let graph = graph(
            nodes: [
                (1, 47.6300, 12.8560), (2, 47.6300, 12.8600), (3, 47.6310, 12.8620),
                (4, 47.6290, 12.8620), (5, 47.6300, 12.8640), (6, 47.6300, 12.8680),
            ],
            ways: [
                (10, [1, 2], "Approach"),
                (11, [2, 3, 5], "North Fork"),
                (12, [2, 4, 5], "South Fork"),
                (13, [5, 6], "Approach"),
            ]
        )
        // About 7.5 m south of the trail, where the matcher moves it from.
        let walked = 47.62993
        let points = [
            fix(walked, 12.8580, at: 0),
            fix(walked, 12.8585, at: 15),
            fix(walked, 12.8590, at: 30),
            fix(walked, 12.8595, at: 45),
            fix(walked, 12.8645, at: 245),
            fix(walked, 12.8650, at: 260),
            fix(walked, 12.8655, at: 275),
            fix(walked, 12.8660, at: 290),
        ]
        return (points, graph)
    }

    /// The fixes of `points` the saved `route` does not write exactly once,
    /// by when each was recorded.
    private static func fixesNotWrittenOnce(_ points: [RecordingPoint], in route: [RouteCoordinate]) -> [Date] {
        points.map(\.timestamp).filter { time in route.count { $0.timestamp == time } != 1 }
    }

    @Test("a confident stretch either side of a gap nothing bridged is saved one point a fix")
    func aGapNothingBridgedMeetsTheTrailAtOnePoint() async throws {
        let walk = Self.unbridgedGap()

        let prepared = try await RecordingPreparation.forSave(
            points: walk.points,
            startedAt: Self.start,
            graph: walk.graph,
            gapDistances: [:]
        )

        let assembly = try #require(prepared.assembly, "the pieces put the saved line together again")
        #expect(assembly.checks.map(\.kind) == [.snapped, .gap, .snapped])
        #expect(assembly.checks.map(\.savedChoice) == [.matched, .gps, .matched])
        #expect(Self.fixesNotWrittenOnce(walk.points, in: prepared.route).isEmpty)
        // Still a guess: the point the gap arrives at says so.
        let arrival = try #require(prepared.route.first { $0.timestamp == walk.points[3].timestamp })
        #expect(arrival.isInferred)
    }

    @Test("a confident stretch either side of one the matcher could not decide is saved one point a fix")
    func anAmbiguousStretchMeetsTheTrailAtOnePoint() async throws {
        let walk = Self.ambiguousSplit()

        let prepared = try await RecordingPreparation.forSave(
            points: walk.points,
            startedAt: Self.start,
            graph: walk.graph,
            gapDistances: [:]
        )

        let assembly = try #require(prepared.assembly, "the pieces put the saved line together again")
        #expect(assembly.checks.map(\.kind) == [.snapped, .ambiguous, .snapped])
        #expect(assembly.checks.map(\.savedChoice) == [.matched, .gps, .matched])
        #expect(Self.fixesNotWrittenOnce(walk.points, in: prepared.route).isEmpty)
    }

    @Test("Edit Route hands a stretch beside one saved as its fixes back to its own, one point a fix, as Stop would")
    func editRouteMeetsAtOnePointAsStopWould() async throws {
        let walk = Self.unbridgedGap()
        let prepared = try await RecordingPreparation.forSave(
            points: walk.points,
            startedAt: Self.start,
            graph: walk.graph,
            gapDistances: [:]
        )
        let match = try #require(prepared.matchResult)
        let sections = RouteReviewSection.sections(in: match)
        var assembly = try #require(prepared.assembly)
        let first = try #require(sections.first)
        #expect(first.kind == .snapped)

        assembly.checks[0].choice = .gps
        let line = assembly.line(saved: prepared.route, raw: prepared.rawRoute)

        var choices = RouteReviewSection.defaultLegChoices(of: sections)
        for legIndex in first.legIndices { choices[legIndex] = .gps }
        let atStop = match.points(resolving: choices).map(\.routeCoordinate)
        #expect(line.route == atStop)
        #expect(Self.fixesNotWrittenOnce(walk.points, in: line.route).isEmpty)
    }
}
