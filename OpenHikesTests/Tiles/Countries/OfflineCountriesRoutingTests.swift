//
//  OfflineCountriesRoutingTests.swift
//  OpenHikesTests
//
//  An area's trail graph: the regions of the routing archive round it, which
//  every download takes beside its map, so a recording, a walk's junctions
//  and the trail maker have the graph there with no signal. An area already
//  down when its build gained them brings them, and only them, the next time
//  the list is read, as it brings its day hikes; of two areas that cover a
//  region, the newer build's answers; and a region the file holds past the
//  bounds of the area's map, cut with a narrower margin, is the download's
//  all the same.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: trail graph")
struct OfflineCountriesRoutingTests {
    /// The region Ljubljana is in, and one far from any area here.
    nonisolated private static let ljubljana = name(at: 46.05, 14.5)
    nonisolated private static let elsewhere = name(at: -22.9, -43.2)

    /// The name of the region a point is in, as the library asks for it.
    nonisolated private static func name(at latitude: Double, _ longitude: Double) -> String {
        let region = TrailGraphRegion(
            containing: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            zoom: RoutingGraphArchive.zoom
        )
        return RoutingGraphArchive.squareName(for: TrailGraphSquare(x: region.x, y: region.y))
    }

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )

    /// The trail graph's file of an area holding `bytes` for Ljubljana's
    /// region.
    nonisolated private static func routing(_ bytes: Data) -> Data {
        guard let tile = SquareArchive.routing.tile(named: ljubljana) else {
            Issue.record("Ljubljana's region is no tile")
            return Data()
        }
        return OfflineCountryFixture.archive(
            [VectorTileAddress(z: tile.zoom, x: tile.x, y: tile.y): bytes],
            maximumZoom: tile.zoom,
            minimumZoom: tile.zoom
        )
    }

    private static let path = TrailGraphSquareFile(ways: [
        TrailGraphSquareFile.Way(
            id: 7,
            highway: "path",
            tags: [.name: "Pot na Rožnik"],
            nodes: [
                TrailGraphSquareFile.Node(id: 70, latitude: 46_050_000, longitude: 14_480_000),
                TrailGraphSquareFile.Node(id: 71, latitude: 46_051_000, longitude: 14_481_000),
            ]
        ),
    ]).encoded()

    @Test("an area's download takes its trail graph, and the archives answer for the regions they cover")
    func downloadedWithTheMap() async throws {
        let routing = Self.routing(Self.path)
        let slovenia = OfflineCountryFixture.country(bytes: basemap, routing: routing)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])
            var openings = 0
            harness.countries.downloadsDidOpen = { openings += 1 }

            harness.countries.download(slovenia)
            #expect(Set(harness.downloader.requests.map(\.key.role)) == [.basemap, .routing])
            try harness.land([.basemap: basemap, .routing: routing])
            await settleDelegateHop(until: "the map has the area") { !harness.archives.isEmpty }

            #expect(harness.archives.trailGraphSquare(named: Self.ljubljana) == Self.path)
            #expect(harness.archives.trailGraphSquare(named: Self.elsewhere) == nil)
            #expect(openings == 1, "what reads the downloads beside the map is told they opened")
        }
    }

    @Test("an area down before its build listed its trail graph brings it, and only it, at the next read of the list")
    func gainedByABuildAlreadyDown() async throws {
        let routing = Self.routing(Self.path)
        let mapOnly = OfflineCountryFixture.country(bytes: basemap)
        let withRouting = OfflineCountryFixture.country(bytes: basemap, routing: routing)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [mapOnly])
            harness.countries.download(mapOnly)
            try harness.land([.basemap: basemap])
            await settleDelegateHop(until: "the area is down") {
                harness.countries.isInstalled("SI") && harness.countries.downloads["SI"] == nil
            }
            let asked = harness.downloader.requests.count

            harness.server.serve(OfflineCountryFixture.manifest([withRouting]))
            await harness.countries.refreshList()

            #expect(harness.downloader.requests.dropFirst(asked).map(\.key.role) == [.routing])
            #expect(harness.countries.isDrawn("SI"), "the map is drawn while it comes")
            try harness.land([.routing: routing])
            await settleDelegateHop(until: "the area has its trail graph") {
                harness.countries.downloads["SI"] == nil
                    && harness.archives.trailGraphSquare(named: Self.ljubljana) != nil
            }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .routing])
            #expect(harness.store.installed().first?.country == withRouting)
            #expect(harness.countries.addition(to: "SI") == nil, "nothing is left to offer")
        }
    }

    /// `country` as the archives hold it once it is open, at `build`: its
    /// map, and its trail graph's file holding `bytes` for Ljubljana's
    /// region, both written to `directory`, installed at `installedAt`.
    private func area(
        _ country: OfflineCountryManifest.Country,
        build: String,
        holding bytes: Data,
        installedAt: Date,
        in directory: URL
    ) throws -> OfflineCountryArchives.Country {
        var listed = country
        listed.build = build
        let url = directory.appending(path: "\(country.id)-routing-\(build).pmtiles")
        try Self.routing(bytes).write(to: url)
        let base = directory.appending(path: "\(country.id)-\(build).pmtiles")
        try basemap.write(to: base)
        return OfflineCountryArchives.Country(
            id: country.id,
            bounds: country.bounds,
            basemap: try PMTilesArchive(contentsOf: base),
            extras: nil,
            record: OfflineCountryStore.Record(country: listed, installedAt: installedAt),
            routing: try PMTilesArchive(contentsOf: url)
        )
    }

    /// An area whose map stops short of Ljubljana's region, by about a
    /// kilometre: the map is cut 3 km round the outline and the trail graph
    /// 5 km (`Scripts/offline-countries.sh`), so its trail graph's file
    /// holds regions past the bounds of its map, and this is one.
    private func shortOfLjubljana() throws -> OfflineCountryManifest.Country {
        let tile = try #require(SquareArchive.routing.tile(named: Self.ljubljana))
        var country = OfflineCountryFixture.country(bytes: basemap)
        country.bounds = OfflineCountryManifest.Bounds(
            west: 13.3, south: 45.4, east: 16.6, north: SlippyTileMath.lat(y: tile.y + 1, z: tile.zoom) - 0.01
        )
        country.outline = OfflineCountryFixture.outline(of: country.bounds)
        return country
    }

    @Test("of two areas that cover a region, the newer build's answers, and the region arrived with the later")
    func newerBuildAnswers() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let older = OfflineCountryFixture.country(bytes: basemap, build: "20261117")
            let newer = OfflineCountryFixture.northernCountry(bytes: basemap)
            let earlier = Date(timeIntervalSince1970: 1_800_000_000)
            let later = earlier.addingTimeInterval(3600)
            let archives = OfflineCountryArchives()
            archives.replace(with: [
                try area(older, build: "20261117", holding: Data("older".utf8), installedAt: later, in: directory),
                try area(newer, build: "20261201", holding: Data("newer".utf8), installedAt: earlier, in: directory),
            ])

            #expect(archives.trailGraphSquare(named: Self.ljubljana) == Data("newer".utf8))
            #expect(archives.trailGraphSquareArrival(named: Self.ljubljana) == later, "the latest download to come")
            #expect(archives.trailGraphSquareArrival(named: Self.elsewhere) == nil)
        }
    }

    @Test("a region the trail graph's file holds past the bounds of the area's map came with the area")
    func regionPastTheMap() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let installedAt = Date(timeIntervalSince1970: 1_800_000_000)
            let archives = OfflineCountryArchives()
            let country = try shortOfLjubljana()
            archives.replace(with: [
                try area(country, build: "20261201", holding: Self.path, installedAt: installedAt, in: directory),
            ])

            #expect(archives.trailGraphSquare(named: Self.ljubljana) == Self.path)
            #expect(
                archives.trailGraphSquareArrival(named: Self.ljubljana) == installedAt,
                "the file the region is read out of says when it came"
            )
            #expect(archives.trailGraphSquareArrival(named: Self.elsewhere) == nil)
        }
    }

    /// A provider kept Ljubljana's region from the tile server, with nothing
    /// on it, before the area came down; the area's map stops short of the
    /// region and its trail graph reaches it. The kept copy is the server's,
    /// so the provider reads the region again out of the download and has
    /// its path, with no signal.
    @Test("a region a provider kept from before the area came is read again out of the trail graph's margin")
    func keptRegionGivesWayPastTheMap() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let clock = TestClock()
            let empty = TrailGraphSquareFile(ways: []).encoded()
            let database = StubTrailCellDatabase(cells: [Self.ljubljana: .found(empty)])
            let archives = OfflineCountryArchives()
            let provider = OverpassTrailGraphProvider(
                directory: directory.appending(path: "graphs", directoryHint: .isDirectory),
                clock: clock.read,
                squares: TrailGraphSquareLibrary(
                    database: database, downloads: archives, layout: .routing, clock: clock.read
                ),
                transport: { _ in throw URLError(.notConnectedToInternet) }
            )
            let point = CLLocationCoordinate2D(latitude: 46.05, longitude: 14.5)
            try await provider.prefetch(around: point)
            #expect(try await provider.cachedGraph(covering: [point])?.edges.isEmpty == true)

            clock.advance(by: 60)
            let country = try shortOfLjubljana()
            archives.replace(with: [
                try area(country, build: "20261201", holding: Self.path, installedAt: clock.now, in: directory),
            ])
            clock.advance(by: 60)
            database.fail(with: URLError(.notConnectedToInternet))

            #expect(await !provider.hasCompleteCachedGraph(covering: [point]), "the kept copy is the server's")
            let assembled = try await provider.assembledGraph(covering: [point])
            #expect(assembled.failure == nil)
            #expect(assembled.graph?.edges.isEmpty == false, "the path the download holds")
            #expect(await provider.hasCompleteCachedGraph(covering: [point]), "read since the area came")
            #expect(database.requests.count == 1, "the server was asked only before the area came")
        }
    }
}
