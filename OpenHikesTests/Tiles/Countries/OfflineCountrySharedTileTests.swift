//
//  OfflineCountrySharedTileTests.swift
//  OpenHikesTests
//
//  Which of two downloaded areas draws a tile near their border, where both
//  files hold it: one with zoom 15 before one without, then the newer build,
//  whatever order the areas were opened in.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Offline country archives: a tile two areas share")
struct OfflineCountrySharedTileTests {
    /// Zoom 16's tile at 46.435° N, 14.190° E, in Slovenia and within the
    /// margin Austria is cut with, and the tiles it is drawn from.
    private static let target = VectorTileAddress(z: 16, x: 35_351, y: 23_200)
    private static let detailTile = VectorTileAddress(z: 15, x: target.x >> 1, y: target.y >> 1)
    private static let basemapTile = VectorTileAddress(z: 14, x: target.x >> 2, y: target.y >> 2)

    nonisolated private static let older = "20261001"
    nonisolated private static let newer = "20261117"

    nonisolated struct Area: Sendable {
        let id: String
        let build: String
        let hasDetail: Bool

        func bytes(zoom: Int, extras: Bool = false) -> Data {
            Data("\(id) \(build) z\(zoom)\(extras ? " extras" : "")".utf8)
        }
    }

    nonisolated struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let areas: [Area]
        /// The place in `areas` of the one that draws the tile, and the zoom
        /// it is drawn from.
        let drawn: Int
        let zoom: Int
    }

    nonisolated private static let cases = [
        Case(
            testDescription: "one area alone",
            areas: [Area(id: "SI", build: newer, hasDetail: true)],
            drawn: 0,
            zoom: 15
        ),
        Case(
            testDescription: "only the later code has zoom 15",
            areas: [
                Area(id: "SI", build: newer, hasDetail: true),
                Area(id: "AT", build: newer, hasDetail: false),
            ],
            drawn: 0,
            zoom: 15
        ),
        Case(
            testDescription: "only the older build has zoom 15",
            areas: [
                Area(id: "SI", build: older, hasDetail: true),
                Area(id: "AT", build: newer, hasDetail: false),
            ],
            drawn: 0,
            zoom: 15
        ),
        Case(
            testDescription: "both have zoom 15, of two builds",
            areas: [
                Area(id: "SI", build: newer, hasDetail: true),
                Area(id: "AT", build: older, hasDetail: true),
            ],
            drawn: 0,
            zoom: 15
        ),
        Case(
            testDescription: "neither has zoom 15, of two builds",
            areas: [
                Area(id: "SI", build: newer, hasDetail: false),
                Area(id: "AT", build: older, hasDetail: false),
            ],
            drawn: 0,
            zoom: 14
        ),
        Case(
            testDescription: "one build, alike",
            areas: [
                Area(id: "SI", build: newer, hasDetail: true),
                Area(id: "AT", build: newer, hasDetail: true),
            ],
            drawn: 1,
            zoom: 15
        ),
    ]

    private func open(_ area: Area, in directory: URL) throws -> OfflineCountryArchives.Country {
        func archive(_ tile: VectorTileAddress, extras: Bool = false) throws -> PMTilesArchive {
            let bytes = OfflineCountryFixture.archive(
                [tile: area.bytes(zoom: tile.z, extras: extras)],
                maximumZoom: tile.z,
                minimumZoom: tile.z
            )
            let file = directory.appending(path: "\(UUID().uuidString).pmtiles")
            try bytes.write(to: file)
            return try PMTilesArchive(contentsOf: file)
        }
        return OfflineCountryArchives.Country(
            id: area.id,
            bounds: OfflineCountryFixture.bounds,
            basemap: try archive(Self.basemapTile),
            extras: try archive(Self.basemapTile, extras: true),
            record: OfflineCountryStore.Record(
                country: OfflineCountryFixture.country(bytes: Data(), id: area.id, build: area.build),
                installedAt: .now
            ),
            detail: area.hasDetail ? try archive(Self.detailTile) : nil,
            detailExtras: area.hasDetail ? try archive(Self.detailTile, extras: true) : nil
        )
    }

    @Test("zoom 15 first, then the newer build, in either order", arguments: cases, [false, true])
    func sharedTile(_ shared: Case, reversed: Bool) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let opened = try shared.areas.map { try open($0, in: directory) }
            let archives = OfflineCountryArchives()
            archives.replace(with: reversed ? opened.reversed() : opened)

            let found = try #require(archives.tile(for: Self.target, deepest: 15, extrasFrom: 13))
            let area = shared.areas[shared.drawn]
            #expect(found.dataTile == (shared.zoom == 15 ? Self.detailTile : Self.basemapTile))
            #expect(found.basemap == area.bytes(zoom: shared.zoom))
            #expect(found.extras == area.bytes(zoom: shared.zoom, extras: true))
        }
    }
}
