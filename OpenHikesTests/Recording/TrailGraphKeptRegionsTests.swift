//
//  TrailGraphKeptRegionsTests.swift
//  OpenHikesTests
//
//  A line whose every region the provider keeps: its junctions, the forks it
//  passes, its surfaces and its grades are read with no signal and nothing
//  asked for, and the graph assembled for it is the cache's own, whole.
//
//  Asserted on requests, because a reader that asked again would give the
//  same answer wherever there is signal.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Synchronization
import Testing

// swiftlint:disable no_magic_numbers

/// Overpass with no signal: every request fails, and is counted.
nonisolated private final class CountedOverpass: Sendable {
    private let count = Mutex(0)

    var requests: Int { count.withLock { $0 } }

    func respond() throws -> OverpassHTTPResponse {
        count.withLock { $0 += 1 }
        throw URLError(.notConnectedToInternet)
    }
}

@Suite("Trail graph read where every region is kept")
struct TrailGraphKeptRegionsTests {
    private typealias Fixture = TrailJunctionRealProviderTests

    private static let route = JunctionFixture.line([JunctionFixture.inRegion(-1), JunctionFixture.inRegion(1)])

    /// The regions of ``route``, the middle one with a graded gravel path
    /// that forks, as the tile server holds them.
    private static func server() -> StubTrailCellDatabase {
        let west = Fixture.node(1, JunctionFixture.inRegion(0, -300))
        let middle = Fixture.node(2, JunctionFixture.inRegion(0))
        let east = Fixture.node(3, JunctionFixture.inRegion(0, 300))
        let arm = Fixture.node(4, JunctionFixture.inRegion(0, 280, 100))
        let fork = TrailGraphSquareFile(ways: [
            TrailGraphSquareFile.Way(
                id: 1,
                highway: "path",
                tags: [.sacScale: "hiking", .surface: "gravel"],
                nodes: [west, middle, east]
            ),
            TrailGraphSquareFile.Way(id: 2, highway: "path", tags: [:], nodes: [middle, arm]),
        ]).encoded()
        return StubTrailCellDatabase(cells: [
            Fixture.name(-1): .found(Fixture.trailSquare(inRegion: -1)),
            Fixture.name(0): .found(fork),
            Fixture.name(1): .found(Fixture.trailSquare(inRegion: 1)),
        ])
    }

    private static func provider(
        in directory: URL,
        database: StubTrailCellDatabase,
        overpass: CountedOverpass,
        downloads: StubDownloadedSquares = StubDownloadedSquares(),
        clock: TestClock = TestClock()
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: TrailGraphSquareLibrary(database: database, downloads: downloads, clock: clock.read),
            transport: { _ in try overpass.respond() }
        )
    }

    @Test("a line's junctions, forks, surfaces and grades are read again with no signal, asking for nothing")
    func everyReaderAsksForNothing() async throws {
        let directory = Fixture.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = Self.server()
        let overpass = CountedOverpass()
        let provider = Self.provider(in: directory, database: database, overpass: overpass)
        let profile = Fixture.line
        let junctions = try await TrailJunctionFinder.find(along: profile, from: provider)
        let passes = try await TrailJunctionFinder.passDistances(along: profile, from: provider)
        let breakdowns = await HikeTrailAnalysis.breakdowns(route: Self.route, provider: provider)
        let runs = await HikeTrailAnalysis.difficultyRuns(route: Self.route, provider: provider)
        try #require(junctions.junctions.count == 1)
        try #require(passes.count == 1)
        try #require((breakdowns.surface?.meters(for: .gravel) ?? 0) > 0)
        try #require(!runs.isEmpty)
        #expect(database.requests.count == 3, "each region is fetched once, whichever reader is first")

        database.fail(with: URLError(.notConnectedToInternet))

        let found = try await TrailJunctionFinder.find(along: profile, from: provider)
        #expect(database.requests.count == 3)
        #expect(found.junctions == junctions.junctions)
        #expect(!found.isPartial)
        #expect(!found.awaitsNetwork)
        #expect(try await TrailJunctionFinder.passDistances(along: profile, from: provider) == passes)
        #expect(database.requests.count == 3)
        let again = await HikeTrailAnalysis.breakdowns(route: Self.route, provider: provider)
        #expect(again.surface?.meters(for: .gravel) == breakdowns.surface?.meters(for: .gravel))
        #expect(again.difficulty?.meters(for: .hiking) == breakdowns.difficulty?.meters(for: .hiking))
        #expect(database.requests.count == 3)
        #expect(await HikeTrailAnalysis.difficultyRuns(route: Self.route, provider: provider).count == runs.count)
        #expect(database.requests.count == 3)
        #expect(overpass.requests == 0)
    }

    /// Overpass's refusal and a cancelled caller each stop a fetch, and
    /// there is none to stop.
    @Test("kept regions are assembled whole while Overpass refuses, for a cancelled caller too")
    func keptRegionsAreRefusedByNothing() async throws {
        let directory = Fixture.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let overpass = CountedOverpass()
        let corridor = Self.route.map(\.clCoordinate)
        let filling = Self.provider(in: directory, database: Self.server(), overpass: overpass, clock: clock)
        let kept = try #require(try await filling.assembledGraph(covering: corridor).graph)
        let deadline = OverpassRetryDeadline()
        deadline.refuse(for: 600, at: clock.now)
        let provider = OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            retryDeadline: deadline,
            transport: { _ in try overpass.respond() }
        )

        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await provider.assembledGraph(covering: corridor)
        }
        for assembled in [try await provider.assembledGraph(covering: corridor), try await cancelled.value] {
            #expect(assembled.graph == kept)
            #expect(assembled.failure == nil)
            #expect(assembled.missingRegions.isEmpty)
        }
        #expect(overpass.requests == 0)
    }

    /// A path in the region past the network's budget, named `route`.
    private static func square(around middle: CLLocationCoordinate2D, naming route: String) -> Data {
        TrailGraphSquareFile(ways: [
            TrailGraphSquareFile.Way(id: 9, highway: "path", tags: [.hikingRoute: route], nodes: [
                TrailGraphSquareLibraryTests.node(1, middle.latitude, middle.longitude),
                TrailGraphSquareLibraryTests.node(2, middle.latitude + 0.001, middle.longitude + 0.001),
            ]),
        ]).encoded()
    }

    /// The region past the budget was kept out of an area since deleted, and
    /// another area holds an earlier build of it: the kept copy is current,
    /// and merged under the earlier build it would lose its edges to it.
    @Test("a kept region past the network's budget is not read over from an earlier build of it")
    func keptRegionPastTheBudgetStands() async throws {
        let directory = Fixture.scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let origin = OverpassTrailGraphDownloadsTests.region
        let regions = (0...OverpassTrailGraphProvider.maximumPrefetchRegions).map { step in
            TrailGraphRegion(zoom: origin.zoom, x: origin.x + step, y: origin.y)
        }
        let middles = regions.map(OverpassTrailGraphDownloadsTests.middle(of:))
        let last = try #require(middles.last)
        let lastName = OverpassTrailGraphDownloadsTests.name(of: try #require(regions.last))
        let clock = TestClock()
        let database = StubTrailCellDatabase()
        let downloads = StubDownloadedSquares()
        downloads.install(Self.square(around: last, naming: "Newer"), as: lastName, at: clock.now)
        let overpass = CountedOverpass()
        let provider = Self.provider(
            in: directory, database: database, overpass: overpass, downloads: downloads, clock: clock
        )
        for middle in middles { try await provider.prefetch(around: middle) }
        downloads.install(Self.square(around: last, naming: "Earlier"), as: lastName, at: .distantPast)
        let (requests, reads) = (database.requests.count, downloads.reads)

        let assembled = try await provider.assembledGraph(covering: middles)

        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Newer"])
        #expect(!assembled.isPartial)
        #expect(downloads.reads == reads)
        #expect(database.requests.count == requests)
        #expect(overpass.requests == 0)
    }
}

// swiftlint:enable no_magic_numbers
