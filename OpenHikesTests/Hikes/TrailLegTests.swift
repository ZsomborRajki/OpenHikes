//
//  TrailLegTests.swift
//  OpenHikesTests
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail leg")
struct TrailLegTests {
    private static let ends = TrailLegEnds(
        start: RouteCoordinate(latitude: 47.63, longitude: 12.86),
        end: RouteCoordinate(latitude: 47.634, longitude: 12.86)
    )
    private static let west = way(through: 12.858, meters: 540, seconds: 300)
    private static let east = way(through: 12.862, meters: 560, seconds: 420)
    private static let further = way(through: 12.866, meters: 700, seconds: nil)

    private static func way(through longitude: Double, meters: Double, seconds: TimeInterval?) -> TrailLegPath {
        TrailLegPath(
            coordinates: [ends.start, RouteCoordinate(latitude: 47.632, longitude: longitude), ends.end],
            distanceMeters: meters,
            travelTime: seconds
        )
    }

    /// The map draws a leg's line again only where the leg is no longer equal.
    @Test(
        "a way taken brings its own shape, length, time and state, and given back leaves the leg as it was",
        arguments: [true, false]
    )
    func aWayGivenBackLeavesTheSameLeg(isOnARememberedWay: Bool) throws {
        let answered = TrailLeg(
            id: UUID(),
            ends: Self.ends,
            route: TrailLegRoute(path: Self.west, snap: .unmapped(.endpointOffNetwork), alternatives: [Self.east])
        )
        let remembered = answered.taking(TrailLegChoice(Self.further, between: Self.ends))
        try #require(remembered.path == Self.further && remembered.snap == .snapped)
        let leg = isOnARememberedWay ? remembered : answered
        let offered = isOnARememberedWay ? [Self.west, Self.east] : [Self.east]
        try #require(leg.alternatives.count == offered.count)

        for (index, way) in offered.enumerated() {
            let taken = try #require(leg.choosing(alternative: index))
            #expect(taken.path == way)
            #expect(taken.snap == .unmapped(.endpointOffNetwork), "what the router said of both its ways")
            #expect(taken.choosing(alternative: index) == leg)
        }
    }

    @Test("a way chosen in version 1.8.1 is drawn as it was written down, and written down the same")
    func anInstalledBuildsChoiceIsReadAndWritten() throws {
        let written = #"{"coordinates":[{"latitude":47.63,"longitude":12.86},{"latitude":47.632,"longitude":12.862},"#
            + #"{"latitude":47.634,"longitude":12.86}],"distanceMeters":560,"end":{"latitude":47.634,"#
            + #""longitude":12.86},"hasUncheckedAccess":true,"start":{"latitude":47.63,"longitude":12.86},"#
            + #""travelTime":420}"#
        let leg = TrailLeg(try JSONDecoder().decode(TrailLegChoice.self, from: Data(written.utf8)))
        #expect(leg.ends == Self.ends)
        #expect(leg.path == Self.east)
        #expect(leg.snap == .unmapped(.endpointOffNetwork))

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(data: try encoder.encode(TrailLegChoice(leg)), encoding: .utf8) == written)
    }
}
