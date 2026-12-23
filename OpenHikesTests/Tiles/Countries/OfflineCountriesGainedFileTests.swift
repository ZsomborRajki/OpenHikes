//
//  OfflineCountriesGainedFileTests.swift
//  OpenHikesTests
//
//  A file every download takes that a build gained after an area of it was
//  down: the area brings it, and only it, the next time the list is read.
//  The heights are a switch's, so an area down only offers them
//  (`OfflineCountriesElevationTests`).
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: a file the build gained")
struct OfflineCountriesGainedFileTests {
    private typealias Role = OfflineCountryManifest.Role

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )
    private let detail = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 15, x: 17_704, y: 11_649): Data("z15".utf8)],
        maximumZoom: 15,
        minimumZoom: 15
    )

    /// Every set of squares but the heights, so one added later has to be
    /// brought too. *Extra Detail* is off, with zoom 15 on the list.
    @Test(
        "an area down before its build listed a set's squares brings them, and only them, at the next read of the list",
        arguments: OfflineCountryFixture.squareRoles.filter { $0 != .elevation }
    )
    func gainedByABuildAlreadyDown(_ role: OfflineCountryManifest.Role) async throws {
        let set = try #require(OfflineCountryFixture.squares(of: role))
        let square = OfflineCountryFixture.squareName(in: set, at: 46.05, 14.51)
        let bytes = Data("a square".utf8)
        let squares = OfflineCountryFixture.squareFile(of: set, named: square, holding: bytes)
        let mapOnly = OfflineCountryFixture.country(bytes: basemap, detail: detail)
        var withSquares = mapOnly
        withSquares.files.append(
            OfflineCountryFixture.file(role, name: "SI-\(role.rawValue)-\(mapOnly.build).pmtiles", bytes: squares)
        )
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [mapOnly])
            harness.countries.setIncludesDetail(false)
            harness.countries.download(mapOnly)
            try harness.land([.basemap: basemap])
            await settleDelegateHop(until: "the area is down") {
                harness.countries.isInstalled("SI") && harness.countries.downloads["SI"] == nil
            }
            let asked = harness.downloader.requests.count

            harness.server.serve(OfflineCountryFixture.manifest([withSquares]))
            await harness.countries.refreshList()

            #expect(harness.downloader.requests.dropFirst(asked).map(\.key.role) == [role])
            #expect(harness.countries.isDrawn("SI"), "the map is drawn while they come")
            try harness.land([role: squares])
            await settleDelegateHop(until: "the area has its squares") {
                harness.countries.downloads["SI"] == nil
                    && harness.archives.squares(named: [square], of: set) == [square: bytes]
            }

            #expect(harness.countries.installed["SI"]?.files.map(\.role) == [.basemap, role])
            #expect(harness.countries.installed["SI"]?.hasDetail == false)
            #expect(try harness.store.indexedRecords().first?.country == withSquares)
            #expect(withSquares.files(with: .elevation).allSatisfy(harness.fileExists))
            #expect(harness.countries.addition(to: "SI") == nil, "nothing is left to offer")
        }
    }
}
