//
//  OfflineCountriesPlacesTests.swift
//  OpenHikesTests
//
//  An area's places: the squares of the places archive round it, which every
//  download takes beside its map, so a place search there is answered with no
//  signal.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Offline countries: places")
struct OfflineCountriesPlacesTests {
    /// The square Ljubljana is in, and one far from any area here.
    nonisolated private static let ljubljana = OfflineCountryFixture.squareName(in: .places, at: 46.05, 14.5)
    nonisolated private static let elsewhere = OfflineCountryFixture.squareName(in: .places, at: -22.9, -43.2)

    private let basemap = OfflineCountryFixture.archive(
        [VectorTileAddress(z: 14, x: 8852, y: 5824): Data("z14".utf8)],
        maximumZoom: 14
    )

    /// The places' file of an area holding `bytes` for Ljubljana's square.
    nonisolated private static func places(_ bytes: Data) -> Data {
        OfflineCountryFixture.squareFile(of: .places, named: ljubljana, holding: bytes)
    }

    private static let castle = PlaceSquareFile(places: [
        PlaceSquareLibraryTests.node(7, 46.049, 14.508, ["tourism": "viewpoint", "name": "Ljubljanski grad"]),
    ]).encoded()

    @Test("an area's download takes its places, and the archives answer for the squares they cover")
    func downloadedWithTheMap() async throws {
        let places = Self.places(Self.castle)
        let slovenia = OfflineCountryFixture.country(bytes: basemap, places: places)
        try await OfflineCountryFixture.withDirectory { directory in
            let harness = await OfflineCountryHarness.make(in: directory, offering: [slovenia])

            harness.countries.download(slovenia)
            #expect(Set(harness.downloader.requests.map(\.key.role)) == [.basemap, .places])
            try harness.land([.basemap: basemap, .places: places])
            await settleDelegateHop(until: "the map has the area") { !harness.archives.isEmpty }

            let found = harness.archives.placeSquares(named: [Self.ljubljana, Self.elsewhere])
            #expect(found == [Self.ljubljana: Self.castle], "a square no area covers is left out")
        }
    }
}
