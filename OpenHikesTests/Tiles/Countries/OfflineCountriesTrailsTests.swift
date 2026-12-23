//
//  OfflineCountriesTrailsTests.swift
//  OpenHikesTests
//
//  An area's day hikes: the squares of the trails archive round it, which
//  every download takes beside its map, so the Community tab searches them
//  with no signal. An area already down when its build gained them brings
//  them, and only them, the next time the list is read, whatever it has or
//  lacks of its zoom 15.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: day hikes")
struct OfflineCountriesTrailsTests {
    /// The square Ljubljana is in, and one far from any area here.
    nonisolated private static let ljubljana = TrailCellFixture.name(at: 46.05, 14.5)
    nonisolated private static let elsewhere = TrailCellFixture.name(at: -22.9, -43.2)

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )
    private let detail = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 15, x: 17_704, y: 11_649): Data("z15".utf8)],
        maximumZoom: 15,
        minimumZoom: 15
    )

    /// The day hikes' file of an area holding `bytes` for Ljubljana's square.
    nonisolated private static func trails(_ bytes: Data) -> Data {
        OfflineCountryFixture.squareFile(of: .trails, named: ljubljana, holding: bytes)
    }

    private static let loop = TrailCellFile(relations: [
        TrailCellFixture.relation(
            7,
            name: "Rožnik",
            from: TrailCellFixture.point(46.05, 14.48),
            to: TrailCellFixture.point(46.06, 14.49)
        ),
    ]).encoded()

    @Test("an area's download takes its day hikes, and the archives answer for the squares they cover")
    func downloadedWithTheMap() async throws {
        let trails = Self.trails(Self.loop)
        let slovenia = OfflineCountryFixture.country(bytes: basemap, trails: trails)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])

            harness.countries.download(slovenia)
            #expect(Set(harness.downloader.requests.map(\.key.role)) == [.basemap, .trails])
            try harness.land([.basemap: basemap, .trails: trails])
            await settleDelegateHop(until: "the map has the area") { !harness.archives.isEmpty }

            let found = harness.archives.trailCells(named: [Self.ljubljana, Self.elsewhere])
            #expect(found == [Self.ljubljana: Self.loop])
        }
    }

    /// The same with no zoom 15 down is every such file's
    /// (`OfflineCountriesGainedFileTests`).
    @Test("an area down with its zoom 15 brings its build's day hikes, and only them, at the next read of the list")
    func gainedBesideTheDetail() async throws {
        let trails = Self.trails(Self.loop)
        let mapOnly = OfflineCountryFixture.country(bytes: basemap, detail: detail)
        let withTrails = OfflineCountryFixture.country(bytes: basemap, detail: detail, trails: trails)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [mapOnly])
            harness.countries.setIncludesDetail(true)
            harness.countries.download(mapOnly)
            try harness.land([.basemap: basemap, .detail: detail])
            await settleDelegateHop(until: "the area is down") {
                harness.countries.isInstalled("SI") && harness.countries.downloads["SI"] == nil
            }
            let asked = harness.downloader.requests.count

            harness.server.serve(OfflineCountryFixture.manifest([withTrails]))
            await harness.countries.refreshList()

            #expect(harness.downloader.requests.dropFirst(asked).map(\.key.role) == [.trails])
            #expect(harness.countries.isDrawn("SI"), "the map is drawn while they come")
            try harness.land([.trails: trails])
            await settleDelegateHop(until: "the area has its day hikes") {
                harness.countries.downloads["SI"] == nil
                    && !harness.archives.trailCells(named: [Self.ljubljana]).isEmpty
            }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .detail, .trails])
            #expect(harness.countries.installed["SI"]?.hasDetail == true)
            #expect(try harness.store.indexedRecords().first?.country == withTrails)
            let extras = OfflineCountryExtras(detail: true, elevation: true)
            #expect(withTrails.files(with: extras).allSatisfy(harness.fileExists))
        }
    }

    /// With *Extra Detail* on over an area down without its zoom 15: the day
    /// hikes are every download's, and megabytes; the zoom 15 is the
    /// switch's, and the hiker's to ask for.
    @Test("an area down without its zoom 15 brings its build's day hikes unasked, and only offers its zoom 15")
    func dayHikesWithoutDetail() async throws {
        let trails = Self.trails(Self.loop)
        let mapOnly = OfflineCountryFixture.country(bytes: basemap, detail: detail)
        let withTrails = OfflineCountryFixture.country(bytes: basemap, detail: detail, trails: trails)
        try await OfflineCountryFixture.withDirectory { directory in
            let store = OfflineCountryStore(directory: directory)
            try store.prepare()
            try basemap.write(to: store.fileURL(for: try #require(mapOnly.files.first)))
            try store.write(installed: [OfflineCountryStore.Record(country: mapOnly, installedAt: .now)])
            try store.cache(OfflineCountryFixture.manifest([withTrails]))
            let harness = await OfflineCountryHarness.make(in: directory, offering: [withTrails])
            #expect(harness.downloader.requests.map(\.key.role) == [.trails])

            harness.downloader.fail(.trails, resumeData: nil)
            await harness.countries.retry("SI")
            #expect(harness.downloader.requests.map(\.key.role) == [.trails, .trails], "and so does a retry")
            try harness.land([.trails: trails])
            await settleDelegateHop(until: "the day hikes are in") {
                harness.countries.downloads["SI"] == nil
                    && !harness.archives.trailCells(named: [Self.ljubljana]).isEmpty
            }
            #expect(try harness.store.indexedRecords().first?.country == withTrails)
            #expect(harness.store.pending().isEmpty)
            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, .trails])
            #expect(harness.downloader.requests.count == 2, "the zoom 15 is not asked for")
            #expect(harness.countries.addition(to: "SI")?.files.map(\.role) == [.detail])
        }
    }
}
