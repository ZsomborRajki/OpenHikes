//
//  MergedCommunityTransportTests+Outlines.swift
//  OpenHikesTests
//
//  Whose lines come with the rows, and whose are CloudKit's to answer.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

extension MergedCommunityTransportTests {
    /// A route of more points than an outline may have, with bends that the
    /// thinning keeps.
    private static func winding(_ relationID: Int64) -> CuratedTrail {
        var trail = trail(relationID, named: "Wimbachweg", metersNorth: Offset.near)
        let step = 0.0001
        let swing = 0.01
        let pointsPerRadian = 30.0
        trail.route = (0..<CommunityRouteOutline.maximumPoints * 3).map { index in
            RouteCoordinate(
                latitude: center.latitude + Double(index) * step,
                longitude: center.longitude + swing * sin(Double(index) / pointsPerRadian)
            )
        }
        return trail
    }

    /// The routes are in hand when their rows are made, so nothing is asked for
    /// a line of theirs: neither CloudKit, which has none, nor the source they
    /// came out of.
    @Test("an answer brings its routes' lines, thinned, and leaves the published hikes' to be asked for")
    func anAnswerBringsItsRoutesLines() async throws {
        let long = Self.winding(Relation.wimbach)
        let short = Self.trail(Relation.almbach, named: "Almbachweg", metersNorth: Offset.far)
        let merged = Self.merged(
            published: [Self.published("listing-a", metersNorth: Offset.nearest)],
            curated: [long, short]
        )

        let answer = try await Self.answer(merged)

        let longID = CommunityIdentity.curated(relationID: Relation.wimbach)
        let shortID = CommunityIdentity.curated(relationID: Relation.almbach)
        #expect(answer.listings.map(\.id) == ["listing-a", longID, shortID])
        #expect(Set(answer.outlines.keys) == [longID, shortID])
        #expect(answer.outlines[longID] == CommunityRouteOutline.simplified(long.route).map(RouteCoordinate.init))
        #expect((3...CommunityRouteOutline.maximumPoints).contains(answer.outlines[longID]?.count ?? 0))
        #expect(answer.outlines[shortID]?.count == short.route.count)
        #expect(merged.cloudKit.recording.outlineRequests.isEmpty)
        #expect(merged.overpass.recording.trailRequests.isEmpty)
    }

    /// CloudKit is held shut until the routes are up, so theirs is the half
    /// handed up.
    @Test("routes handed up while CloudKit is still out bring their lines", .timeLimit(.minutes(1)))
    func anEarlyHalfBringsItsLines() async throws {
        let merged = Self.merged(curated: [Self.winding(Relation.wimbach)])
        let gate = TestGate()
        merged.cloudKit.beforeListingsReturn = { await gate.wait() }
        let early = Mutex<[CommunityNearbyAnswer]>([])

        let request = Task {
            try await merged.transport.listings(
                near: Self.area,
                limit: Self.page,
                excluding: [],
                scope: .withCuratedTrails,
                firstHalf: { half in early.withLock { $0.append(half) } }
            )
        }
        // Opened out here and not by the half itself, or a transport that hands
        // up none would wait for ever.
        await settleDelegateHop(until: "the routes to be handed up, CloudKit still out") {
            early.withLock { !$0.isEmpty } && gate.isHolding
        }
        gate.open()
        let answer = try await request.value

        let halves = early.withLock { $0 }
        let half = try #require(halves.first)
        #expect(Set(half.outlines.keys) == [CommunityIdentity.curated(relationID: Relation.wimbach)])
        #expect(half.outlines == answer.outlines)
    }

    @Test("a route whose line was refused, or that found no room, brings none")
    func onlyDrawnRowsBringLines() async throws {
        let refused = Self.merged(curated: [Self.winding(Relation.wimbach)])
        refused.overpass.geometryResult = .refused(.busy)
        let crowded = Self.merged(
            published: [Self.published("listing-a", metersNorth: Offset.nearest)],
            curated: [Self.winding(Relation.wimbach), Self.winding(Relation.almbach)]
        )

        let refusedAnswer = try await Self.answer(refused)
        let crowdedAnswer = try await Self.answer(crowded, limit: 2)

        #expect(refusedAnswer.listings.count == 1)
        #expect(refusedAnswer.outlines.isEmpty)
        #expect(Array(crowdedAnswer.outlines.keys) == [CommunityIdentity.curated(relationID: Relation.wimbach)])
    }

    /// The map draws no match until it is opened, and a match's row draws only a
    /// line the nearby list has.
    @Test("a typed name's routes bring no line")
    func aTypedNameBringsNoLine() async throws {
        let merged = Self.merged(curated: [Self.winding(Relation.wimbach)])

        let answer = try await merged.transport.listings(
            matching: "wimbach",
            near: Self.area,
            limit: Self.page,
            excluding: [],
            firstHalf: { _ in /* not watched */ }
        )

        #expect(answer.listings.count == 1)
        #expect(answer.outlines.isEmpty)
    }

    @Test("a published hike's line is CloudKit's to answer, and so is its failure")
    func publishedOutlinesAreCloudKits() async throws {
        let merged = Self.merged()
        let listing = Self.published("listing-a", metersNorth: Offset.nearest)
        let line = [
            RouteCoordinate(latitude: Self.center.latitude, longitude: Self.center.longitude),
            RouteCoordinate(latitude: Self.center.latitude, longitude: Self.center.longitude + 0.001),
        ]
        merged.cloudKit.outlinesResult = .success(["listing-a": line])

        #expect(try await merged.transport.outlines(for: [listing]) == ["listing-a": line])
        #expect(merged.cloudKit.recording.outlineRequests == [["listing-a"]])

        merged.cloudKit.outlinesResult = .failure(.unreachable)
        await #expect(throws: CommunityFailure.unreachable) {
            try await merged.transport.outlines(for: [listing])
        }
        #expect(merged.overpass.recording.isQuiet)
    }
}
