//
//  OfflineCountriesRoutingTests.swift
//  OpenHikesTests
//
//  An area's trail graph: the regions of the routing archive round it, which
//  every download takes beside its map, so a recording, a walk's junctions
//  and the trail maker have the graph there with no signal. An area already
//  down when its build gained them brings them, and only them, the next time
//  the list is read, as it brings its day hikes; and of two areas that cover
//  a region, the newer build's answers.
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

    @Test("of two areas that cover a region, the newer build's answers, and the region arrived with the later")
    func newerBuildAnswers() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let older = OfflineCountryFixture.country(bytes: basemap, build: "20261117")
            let newer = OfflineCountryFixture.northernCountry(bytes: basemap)
            func area(
                _ country: OfflineCountryManifest.Country,
                build: String,
                holding bytes: Data,
                installedAt: Date = .now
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
            let earlier = Date(timeIntervalSince1970: 1_800_000_000)
            let later = earlier.addingTimeInterval(3600)
            let archives = OfflineCountryArchives()
            archives.replace(with: [
                try area(older, build: "20261117", holding: Data("older".utf8), installedAt: later),
                try area(newer, build: "20261201", holding: Data("newer".utf8), installedAt: earlier),
            ])

            #expect(archives.trailGraphSquare(named: Self.ljubljana) == Data("newer".utf8))
            #expect(archives.trailGraphSquareArrival(named: Self.ljubljana) == later, "the latest download to come")
            #expect(archives.trailGraphSquareArrival(named: Self.elsewhere) == nil)
        }
    }
}
