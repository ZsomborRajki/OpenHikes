//
//  TrailJunctionRegionTests.swift
//  OpenHikesTests
//
//  Which of the trail graph's regions a line's junctions are read from. A
//  sparse line, a GPX file with a point every few kilometres, runs through
//  regions it keeps no point in, and a fork in one is on the line as much
//  as one beside a point. A pause across a region is a drive or a lift, and
//  asks for nothing there.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail junctions in regions between a line's points")
struct TrailJunctionRegionTests {
    static func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion {
        TrailGraphRegion(containing: coordinate, zoom: TrailGraphSquareGrid.regionZoom)
    }

    /// Five regions in a row: a fork in the second and the fourth, and the
    /// trail with no junction on it in the others.
    static func provider() -> GridTrailGraphProvider {
        GridTrailGraphProvider(graphs: [
            JunctionFixture.region(-1): JunctionFixture.trail(inRegion: -1),
            JunctionFixture.region(0): JunctionFixture.fork(inRegion: 0),
            JunctionFixture.region(1): JunctionFixture.trail(inRegion: 1),
            JunctionFixture.region(2): JunctionFixture.fork(inRegion: 2),
            JunctionFixture.region(3): JunctionFixture.trail(inRegion: 3),
        ])
    }

    /// One leg walked across the region of the first fork, with a point
    /// either side of it and none in it, then a pause across the region of
    /// the second, and a few hundred metres walked.
    static let line = RouteProfile(route: JunctionFixture.line(
        [
            JunctionFixture.inRegion(-1),
            JunctionFixture.inRegion(1),
            JunctionFixture.inRegion(3),
            JunctionFixture.inRegion(3, 500),
        ],
        pausedAt: [2]
    ))

    @Test("a fork in a region a walked leg crosses between points is said, and one a pause crosses is not asked for")
    func forkBetweenPoints() async throws {
        let provider = Self.provider()

        let junctions = try await TrailJunctionFinder.junctions(along: Self.line, from: provider)

        let junction = try #require(junctions.first)
        #expect(junctions.count == 1)
        #expect(junction.towardsEnd == .keepRight)
        #expect(junction.towardsStart == nil)
        // The middle of the first leg, which is the middle of its region.
        #expect(junction.distanceMeters.isApproximatelyEqual(to: Self.line.distances[1] / 2, absoluteTolerance: 1))
        // In the order the line reaches them, and the paused leg's region
        // not at all.
        let fetched = await provider.fetchedRegions()
        #expect(fetched == [-1, 0, 1, 3].map(JunctionFixture.region))
    }

    @Test("a line whose points' regions are all kept still reads the region a leg crosses between them")
    func keptPointsRegions() async throws {
        let provider = Self.provider()
        for point in Self.line.coordinates {
            await provider.prefetch(around: point)
        }

        let junctions = try await TrailJunctionFinder.junctions(along: Self.line, from: provider)

        #expect(junctions.count == 1)
        let fetched = await provider.fetchedRegions()
        #expect(fetched == [-1, 1, 3, 0].map(JunctionFixture.region))
    }

    /// What Edit Route bounds a pull on the map by: every junction the line
    /// passes.
    @Test("a fork between two of a sparse line's points bounds a pull in Edit Route")
    func passBetweenPoints() async throws {
        let passes = try await TrailJunctionFinder.passDistances(along: Self.line, from: Self.provider())

        #expect(passes.count == 1)
        #expect(try #require(passes.first).isApproximatelyEqual(to: Self.line.distances[1] / 2, absoluteTolerance: 1))
    }

    /// Forty kilometres north and forty east: no junction is looked for
    /// along a leg that long, so no region it crosses is asked for, and a
    /// jump in a corrupt file spends none of the provider's requests.
    @Test("a leg too long to be searched for junctions asks for no region between its ends")
    func longLegAsksForItsEnds() async throws {
        let start = JunctionFixture.inRegion(0)
        let end = JunctionFixture.inRegion(0, 40_000, 40_000)
        let provider = Self.provider()

        let junctions = try await TrailJunctionFinder.junctions(
            along: RouteProfile(route: JunctionFixture.line([start, end])),
            from: provider
        )

        #expect(junctions.isEmpty)
        let fetched = await provider.fetchedRegions()
        #expect(fetched == [Self.region(containing: start), Self.region(containing: end)])
    }

    /// A provider places no point that is not a number, so a leg from or to
    /// one is no ground to read, and finding its region would trap.
    @Test("a point that names no place adds no region either side of it")
    func pointNamingNoPlace() {
        let nowhere = CLLocationCoordinate2D(latitude: .nan, longitude: .nan)
        let ends = [JunctionFixture.inRegion(-1), JunctionFixture.inRegion(1)]
        let broken = RouteProfile(route: JunctionFixture.line([ends[0], nowhere, ends[1]]))

        let corridor = TrailJunctionFinder.corridor(along: broken, for: Self.provider())

        #expect(corridor.map(Self.region(containing:)) == ends.map(Self.region(containing:)))
    }
}

// swiftlint:enable no_magic_numbers
