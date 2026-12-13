//
//  TrailJunctionRealProviderTests.swift
//  OpenHikesTests
//
//  A fork between two points of a sparse line, read through the provider a
//  launch builds: ``OverpassTrailGraphProvider`` over a
//  ``TrailGraphSquareLibrary`` with stub downloads and a stub server, never
//  the network. With no signal and the fork's region downloaded, and with
//  signal and the region on the server, the fork is said.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail junctions between a sparse line's points, through the real provider")
struct TrailJunctionRealProviderTests {
    static func node(_ id: Int64, _ coordinate: CLLocationCoordinate2D) -> TrailGraphSquareFile.Node {
        TrailGraphSquareLibraryTests.node(id, coordinate.latitude, coordinate.longitude)
    }

    static func forkSquare(inRegion step: Int) -> Data {
        let base = Int64(100 * (step + 10))
        let arm = 70 * Double.pi / 180
        let west = node(base, JunctionFixture.inRegion(step, -300))
        let middle = node(base + 1, JunctionFixture.inRegion(step))
        let east = node(base + 2, JunctionFixture.inRegion(step, 300))
        let armEnd = node(base + 3, JunctionFixture.inRegion(step, 300 * sin(arm), 300 * cos(arm)))
        return TrailGraphSquareFile(ways: [
            TrailGraphSquareFile.Way(id: base, highway: "path", tags: [:], nodes: [west, middle, east]),
            TrailGraphSquareFile.Way(id: base + 1, highway: "path", tags: [:], nodes: [middle, armEnd]),
        ]).encoded()
    }

    static func trailSquare(inRegion step: Int) -> Data {
        let base = Int64(100 * (step + 10))
        return TrailGraphSquareFile(ways: [
            TrailGraphSquareFile.Way(
                id: base,
                highway: "path",
                tags: [:],
                nodes: [
                    node(base, JunctionFixture.inRegion(step, -300)),
                    node(base + 1, JunctionFixture.inRegion(step, 300)),
                ]
            ),
        ]).encoded()
    }

    static func name(_ step: Int) -> String {
        OverpassTrailGraphDownloadsTests.name(of: JunctionFixture.region(step))
    }

    /// Two sparse points, one in region -1 and one in region 1; the fork is
    /// in region 0, which neither point is in.
    static let line = RouteProfile(
        route: JunctionFixture.line([JunctionFixture.inRegion(-1), JunctionFixture.inRegion(1)])
    )

    static func provider(
        in directory: URL,
        database: StubTrailCellDatabase,
        downloads: StubDownloadedRegions
    ) -> OverpassTrailGraphProvider {
        let clock = TestClock()
        return OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: TrailGraphSquareLibrary(
                database: database,
                downloads: downloads,
                layout: .routing,
                clock: clock.read
            ),
            transport: { _ in throw URLError(.notConnectedToInternet) }
        )
    }

    static func scratch() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trail-junction-provider-\(UUID().uuidString)")
    }

    @Test("no signal, only the middle region downloaded: the fork is warned of")
    func noSignalMiddleDownloaded() async throws {
        let directory = Self.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let downloads = StubDownloadedRegions([Self.name(0): Self.forkSquare(inRegion: 0)])
        let provider = Self.provider(in: directory, database: database, downloads: downloads)

        let found = try await TrailJunctionFinder.find(along: Self.line, from: provider)

        #expect(found.junctions.map(\.towardsEnd) == [.keepRight])
        #expect(found.isPartial, "the two ends' regions could not be read")
        #expect(found.awaitsNetwork)
        let first = try #require(found.junctions.first)
        #expect(first.distanceMeters.isApproximatelyEqual(to: Self.line.distances[1] / 2, absoluteTolerance: 1))
        let passes = try await TrailJunctionFinder.passDistances(along: Self.line, from: provider)
        #expect(passes.count == 1)
    }

    @Test("no signal, the whole line downloaded: the fork is warned of and the line is whole")
    func noSignalAllDownloaded() async throws {
        let directory = Self.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let downloads = StubDownloadedRegions([
            Self.name(-1): Self.trailSquare(inRegion: -1),
            Self.name(0): Self.forkSquare(inRegion: 0),
            Self.name(1): Self.trailSquare(inRegion: 1),
        ])
        let provider = Self.provider(in: directory, database: database, downloads: downloads)

        let found = try await TrailJunctionFinder.find(along: Self.line, from: provider)

        #expect(found.junctions.map(\.towardsEnd) == [.keepRight])
        #expect(!found.isPartial)
        #expect(database.requests.isEmpty)
        // And a second read goes by the cache, whole.
        #expect(await provider.hasCompleteCachedGraph(
            covering: TrailJunctionFinder.corridor(along: Self.line, for: provider)
        ))
        let again = try await TrailJunctionFinder.find(along: Self.line, from: provider)
        #expect(again.junctions.count == 1)
    }

    @Test("with signal, the middle region is fetched from the server and the fork is warned of")
    func withSignal() async throws {
        let directory = Self.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase(cells: [
            Self.name(-1): .found(Self.trailSquare(inRegion: -1)),
            Self.name(0): .found(Self.forkSquare(inRegion: 0)),
            Self.name(1): .found(Self.trailSquare(inRegion: 1)),
        ])
        let provider = Self.provider(in: directory, database: database, downloads: StubDownloadedRegions())

        let found = try await TrailJunctionFinder.find(along: Self.line, from: provider)

        #expect(found.junctions.map(\.towardsEnd) == [.keepRight])
        #expect(!found.isPartial)
        #expect(database.requests == [[Self.name(-1)], [Self.name(0)], [Self.name(1)]])
    }
}

// swiftlint:enable no_magic_numbers
