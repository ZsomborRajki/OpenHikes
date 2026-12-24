//
//  OfflineCountriesSquaresTests.swift
//  OpenHikesTests
//
//  An area's day hikes, trail graph, places and heights: each a file of
//  squares, which a download takes beside its map, so they are there with no
//  signal.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: squares")
struct OfflineCountriesSquaresTests {
    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )

    @Test(
        "an area's download takes a set's squares, and the archives answer for the ones they cover",
        arguments: OfflineCountryFixture.squareRoles
    )
    func downloadedWithTheMap(_ role: OfflineCountryManifest.Role) async throws {
        let set = try #require(OfflineCountryFixture.squares(of: role))
        let square = OfflineCountryFixture.squareName(in: set, at: 46.05, 14.51)
        let elsewhere = OfflineCountryFixture.squareName(in: set, at: -22.9, -43.2)
        let bytes = Data("a square".utf8)
        let squares = OfflineCountryFixture.squareFile(of: set, named: square, holding: bytes)
        var slovenia = OfflineCountryFixture.country(bytes: basemap)
        slovenia.files.append(
            OfflineCountryFixture.file(role, name: "SI-\(role.rawValue)-\(slovenia.build).pmtiles", bytes: squares)
        )
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])
            var openings = 0
            harness.countries.downloadsDidOpen = { openings += 1 }

            harness.countries.download(slovenia)
            #expect(Set(harness.downloader.requests.map(\.key.role)) == [.basemap, role])
            try harness.land([.basemap: basemap, role: squares])
            await settleDelegateHop(until: "the map has the area") { !harness.archives.isEmpty }

            let found = harness.archives.squares(named: [square, elsewhere], of: set)
            #expect(found == [square: bytes], "a square no area covers is left out")
            #expect(openings == 1, "what reads the downloads beside the map is told they opened")
        }
    }
}
