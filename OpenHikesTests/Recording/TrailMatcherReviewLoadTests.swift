//
//  TrailMatcherReviewLoadTests.swift
//  OpenHikesTests
//
//  How much of an ordinary walk the hiker is left to check. GPS noise leaves
//  50–90 of the bundled walk's 329 legs below the confidence margin, drawn as
//  the raw fixes. Asked about each, the hiker would have 74–130 sections to
//  check, against 4–8 with ``TrailMatcher/minimumDeclinedDetourMeters``.
//  `TrailMatcherJunctionTests` holds the other end: a cut switchback corner is
//  offered.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail matcher review load")
struct TrailMatcherReviewLoadTests {
    /// Reproducible GPS noise, so that a change in the results is a change in
    /// the matcher.
    private struct SeededNoise {
        var state: UInt64 = 0xDEAD_BEEF

        mutating func unitInterval() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((state >> 11) & 0xFFFF_FFFF) / Double(0xFFFF_FFFF)
        }

        /// Box-Muller, because a uniform draw never makes the occasional bad
        /// fix that pushes a leg below the confidence margin.
        mutating func gaussian() -> Double {
            let uniform = max(1e-9, unitInterval())
            return (-2 * log(uniform)).squareRoot()
                * cos(2 * .pi * unitInterval())
        }
    }

    /// The bundled GPX walk, jittered by `meters` of horizontal error. Three
    /// seconds between fixes keeps every leg dense, inside both sparse
    /// thresholds.
    private func walk(noise meters: Double) throws -> [RecordingPoint] {
        let url = try #require(
            Bundle.main.url(
                forResource: UITestTrailTagFixture.gpxName,
                withExtension: "gpx"
            ),
            "the app bundle should carry the GPX fixture UI tests import"
        )
        let route = try GPXImport.load(from: url).route
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var noiseSource = SeededNoise()
        return route.enumerated().map { index, coordinate in
            let metersPerDegreeLatitude = 111_320.0
            let latitudeOffset = meters * noiseSource.gaussian() / metersPerDegreeLatitude
            let longitudeOffset = meters * noiseSource.gaussian()
                / (metersPerDegreeLatitude * cos(coordinate.latitude * .pi / 180))
            return RecordingPoint(
                latitude: coordinate.latitude + latitudeOffset,
                longitude: coordinate.longitude + longitudeOffset,
                timestamp: start.addingTimeInterval(Double(index) * 3),
                horizontalAccuracy: max(5, meters),
                elevation: 600
            )
        }
    }

    private func graph() throws -> TrailGraph {
        let provider = try #require(
            BundledTrailGraphProvider(
                fixtureName: UITestTrailTagFixture.trailGraphName
            )
        )
        return try #require(provider.cachedGraph(covering: []))
    }

    @Test(
        "an ordinary walk leaves no leg with another route to choose",
        arguments: [0.0, 3.0, 5.0, 8.0]
    )
    func ordinaryWalkStaysQuiet(noise: Double) throws {
        let points = try walk(noise: noise)

        let result = TrailMatcher.match(points: points, graph: try graph())

        // Were the matcher confident about the whole walk, there would be
        // nothing to keep out.
        let legCount = points.count - 1
        #expect(result.matchedLegCount < legCount)
        #expect(result.ambiguousLegs.isEmpty)
        let sections = RouteReviewSection.sections(in: result)
        #expect(sections.allSatisfy { section in section.kind != .ambiguous })
    }

    @Test("every leg with a route to choose is a question of its own")
    func everyAmbiguousLegIsItsOwnSection() throws {
        let result = TrailMatcher.match(
            points: try walk(noise: 12),
            graph: try graph()
        )
        try #require(!result.ambiguousLegs.isEmpty)

        let sections = RouteReviewSection.sections(in: result).filter { $0.kind == .ambiguous }

        #expect(sections.map(\.legIndices) == result.ambiguousLegs.map { [$0.index] })
        #expect(sections.map(\.alternatives) == result.ambiguousLegs.map(\.alternatives))
    }
}
