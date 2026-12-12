//
//  OverpassTrailGraphDownloadsTests.swift
//  OpenHikesTests
//
//  A trail graph provider over ground a downloaded area covers: with neither
//  the tile server nor Overpass to ask, it has the region; a region it kept
//  from before the download came is read again out of the download, once; and
//  a route longer than it may ask the network about is still given every
//  region a download holds.
//
//  Asserted on requests and on reads of the downloads, because the point of a
//  download is the request that is not made, and the point of a kept region
//  is the read that is not made again.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Synchronization
import Testing

/// Overpass with no signal: every request fails as a phone's does, and is
/// counted.
nonisolated private final class UnreachableOverpass: Sendable {
    private let count = Mutex(0)

    var requests: Int { count.withLock { $0 } }

    func respond() throws -> OverpassHTTPResponse {
        count.withLock { $0 += 1 }
        throw URLError(.notConnectedToInternet)
    }
}

@Suite("Overpass trail graph with downloads")
struct OverpassTrailGraphDownloadsTests {
    /// The hut `OverpassGraphFixture.alpineRoute` runs past, its region, and
    /// the region's name on the tile server and in a download.
    static let hut = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
    static let region = TrailGraphSquareLibraryTests.region
    static let name = name(of: region)
    /// The region as the routing archive holds it, and with nothing in it.
    static let square = TrailGraphSquareFile(ways: [TrailGraphSquareLibraryTests.localPath]).encoded()
    static let empty = TrailGraphSquareFile(ways: []).encoded()

    static func name(of region: TrailGraphRegion) -> String {
        RoutingGraphArchive.squareName(for: TrailGraphSquare(x: region.x, y: region.y))
    }

    /// The middle of `region`, as a route crossing it would pass.
    static func middle(of region: TrailGraphRegion) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: (SlippyTileMath.lat(y: region.y, z: 12) + SlippyTileMath.lat(y: region.y + 1, z: 12)) / 2,
            longitude: (SlippyTileMath.lon(x: region.x, z: 12) + SlippyTileMath.lon(x: region.x + 1, z: 12)) / 2
        )
    }

    private static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trail-graph-downloads-\(UUID().uuidString)")
    }

    private static func provider(
        in directory: URL,
        database: StubTrailCellDatabase,
        downloads: StubDownloadedRegions,
        overpass: UnreachableOverpass,
        clock: TestClock = TestClock()
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: TrailGraphSquareLibrary(
                database: database,
                downloads: downloads,
                layout: .routing,
                clock: clock.read
            ),
            transport: { _ in try overpass.respond() }
        )
    }

    /// The whole of why the file is downloaded: with neither the tile server
    /// nor Overpass to ask, a provider handed the library still has the
    /// region, kept as any region it read.
    @Test("with no signal, a provider has the graph of ground a download covers, and asks no one")
    func providerWithNoSignal() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let overpass = UnreachableOverpass()
        let provider = Self.provider(
            in: directory,
            database: database,
            downloads: StubDownloadedRegions([Self.name: Self.square]),
            overpass: overpass
        )

        let assembled = try await provider.assembledGraph(covering: [Self.hut])

        #expect(assembled.failure == nil, "no region went unread")
        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(await provider.hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(database.requests.isEmpty)
        #expect(overpass.requests == 0)
    }

    /// A region the provider read from the server, empty here, then the area
    /// comes down holding a path there: the kept copy is older than the
    /// download, so it no longer counts, in memory or read back from disk by
    /// the next launch's provider, and the download is read once.
    @Test("a region kept from before a download came is read again out of the download, once")
    func keptRegionGivesWayToADownload() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let database = StubTrailCellDatabase(cells: [Self.name: .found(Self.empty)])
        let downloads = StubDownloadedRegions()
        let overpass = UnreachableOverpass()
        let provider = Self.provider(
            in: directory, database: database, downloads: downloads, overpass: overpass, clock: clock
        )
        try await provider.prefetch(around: Self.hut)
        #expect(try await provider.cachedGraph(covering: [Self.hut])?.edges.isEmpty == true)

        clock.advance(by: 60)
        downloads.install(Self.square, as: Self.name, at: clock.now)
        clock.advance(by: 60)
        database.fail(with: URLError(.notConnectedToInternet))
        let nextLaunch = Self.provider(
            in: directory, database: database, downloads: downloads, overpass: overpass, clock: clock
        )

        #expect(await !provider.hasCompleteCachedGraph(covering: [Self.hut]), "the kept copy is the server's")
        #expect(await !nextLaunch.hasCompleteCachedGraph(covering: [Self.hut]), "and so is the one on disk")
        let assembled = try await provider.assembledGraph(covering: [Self.hut])
        #expect(assembled.failure == nil)
        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(await provider.hasCompleteCachedGraph(covering: [Self.hut]), "read since the download came")
        _ = try await provider.assembledGraph(covering: [Self.hut])
        #expect(downloads.reads == 1, "the copy read out of the download is kept")
        #expect(database.requests.count == 1, "the server was asked only before the download came")
        #expect(overpass.requests == 0)
    }

    /// A region holding one path, named Far Route, from `coordinate`.
    private static func farSquare(around coordinate: CLLocationCoordinate2D) -> Data {
        TrailGraphSquareFile(ways: [
            TrailGraphSquareFile.Way(
                id: 99,
                highway: "path",
                tags: [.hikingRoute: "Far Route"],
                nodes: [
                    TrailGraphSquareLibraryTests.node(991, coordinate.latitude, coordinate.longitude),
                    TrailGraphSquareLibraryTests.node(992, coordinate.latitude + 0.001, coordinate.longitude + 0.001),
                ]
            ),
        ]).encoded()
    }

    /// A route through one more region than the provider may ask the network
    /// about, every region downloaded, and a path in the last: with no
    /// signal, the last region is read off the device all the same.
    @Test("a route past the network's budget is given every region a download holds")
    func pastTheNetworkBudget() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let count = OverpassTrailGraphProvider.maximumPrefetchRegions + 1
        let regions = (0..<count).map { TrailGraphRegion(zoom: 12, x: Self.region.x + $0, y: Self.region.y) }
        let middles = regions.map(Self.middle(of:))
        var held = Dictionary(uniqueKeysWithValues: regions.map { (Self.name(of: $0), Self.empty) })
        held[Self.name(of: try #require(regions.last))] = Self.farSquare(around: try #require(middles.last))
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let overpass = UnreachableOverpass()
        let provider = Self.provider(
            in: directory, database: database, downloads: StubDownloadedRegions(held), overpass: overpass
        )

        let assembled = try await provider.assembledGraph(covering: middles)

        #expect(assembled.failure == nil)
        #expect(!assembled.isPartial)
        #expect(assembled.missingRegions.isEmpty)
        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Far Route"])
        #expect(database.requests.isEmpty)
        #expect(overpass.requests == 0)
    }

    /// The same route with its last region in no download: past the
    /// network's budget it is never asked for, so nothing failed, but the
    /// graph lacks it until a download brings it, which a walk's junction
    /// warnings read the line again for.
    @Test("a route past the network's budget over ground no download holds is read in part")
    func pastTheNetworkBudgetWithoutADownload() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let regions = (0...OverpassTrailGraphProvider.maximumPrefetchRegions).map { step in
            TrailGraphRegion(zoom: 12, x: Self.region.x + step, y: Self.region.y)
        }
        let held = Dictionary(uniqueKeysWithValues: regions.dropLast().map { (Self.name(of: $0), Self.empty) })
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let overpass = UnreachableOverpass()
        let provider = Self.provider(
            in: directory, database: database, downloads: StubDownloadedRegions(held), overpass: overpass
        )

        let assembled = try await provider.assembledGraph(covering: regions.map(Self.middle(of:)))

        #expect(assembled.failure == nil, "nothing was asked for the last region")
        #expect(assembled.isPartial)
        let lastRegion = try #require(regions.last)
        #expect(assembled.missingRegions == [lastRegion])
        #expect(assembled.graph != nil, "the regions a download holds are read")
        #expect(overpass.requests == 0)
    }

    /// The same route with its last region in no download, but kept by the
    /// provider from the tile server, as a recording through it keeps it:
    /// the graph holds it as it stands, and lacks nothing.
    @Test("a region past the network's budget that the provider has kept is not missing")
    func pastTheNetworkBudgetKept() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let regions = (0...OverpassTrailGraphProvider.maximumPrefetchRegions).map { step in
            TrailGraphRegion(zoom: 12, x: Self.region.x + step, y: Self.region.y)
        }
        let lastRegion = try #require(regions.last)
        let last = Self.middle(of: lastRegion)
        let held = Dictionary(uniqueKeysWithValues: regions.dropLast().map { (Self.name(of: $0), Self.empty) })
        let database = StubTrailCellDatabase(cells: [Self.name(of: lastRegion): .found(Self.farSquare(around: last))])
        let overpass = UnreachableOverpass()
        let provider = Self.provider(
            in: directory, database: database, downloads: StubDownloadedRegions(held), overpass: overpass
        )
        try await provider.prefetch(around: last)
        database.fail(with: URLError(.notConnectedToInternet))

        let assembled = try await provider.assembledGraph(covering: regions.map(Self.middle(of:)))

        #expect(assembled.missingRegions.isEmpty)
        #expect(!assembled.isPartial)
        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Far Route"])
        #expect(overpass.requests == 0)
    }
}
