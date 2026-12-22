//
//  OfflineCountryArrivalTests.swift
//  OpenHikesTests
//
//  When what a downloaded area draws from arrived, over what can happen to
//  the area while the app runs: an update, a file its build gained, a file
//  that will not open for a while, a deletion, and another
//  area over the same ground. A tile drawn before then is drawn again, and a
//  trail graph region kept from before then is read again, so a date that
//  went backwards would leave the build before it on the map.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Offline country archives: when an area arrived")
struct OfflineCountryArrivalTests {
    private typealias Role = OfflineCountryManifest.Role

    /// Zoom 14's tile over Ljubljana, and the trail graph's region it is in.
    private static let tile = VectorTileAddress(z: 14, x: 8851, y: 5825)
    private static let region = VectorTileAddress(z: RoutingGraphArchive.zoom, x: tile.x >> 2, y: tile.y >> 2)
    private static let regionName = RoutingGraphArchive.squareName(for: TrailGraphSquare(x: region.x, y: region.y))

    private static let older = "20261001"
    private static let newer = "20261117"
    private static let installed = Date(timeIntervalSinceNow: -48 * 3600)
    private static let installedLater = Date(timeIntervalSinceNow: -24 * 3600)

    private let basemap = OfflineCountryFixture.archive([tile: Data("map".utf8)], maximumZoom: 14)
    private let routing = OfflineCountryFixture.archive(
        [region: Data("graph".utf8)], maximumZoom: region.z, minimumZoom: region.z
    )
    private let archives = OfflineCountryArchives()

    /// Slovenia opened out of `roles`, or another area over its ground.
    private func area(
        in directory: URL,
        id: String = "SI",
        build: String = older,
        installedAt: Date = installed,
        opening roles: [Role] = [.basemap, .routing]
    ) throws -> OfflineCountryArchives.Country {
        try OfflineCountryFixture.opened(
            OfflineCountryFixture.country(bytes: basemap, id: id, build: build, routing: routing),
            holding: [.basemap: basemap, .routing: routing].filter { roles.contains($0.key) },
            in: directory,
            installedAt: installedAt
        )
    }

    private var regionArrival: Date? { archives.trailGraphSquareArrival(named: Self.regionName) }

    /// Expects the map's tiles and the trail graph's region to have arrived
    /// at `date`: a tile drawn just before it is drawn again, and one drawn
    /// at it is current.
    private func expectArrival(_ date: Date, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(regionArrival == date, sourceLocation: sourceLocation)
        expectTiles(from: date, sourceLocation: sourceLocation)
    }

    private func expectTiles(from date: Date, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(archives.redraws(Self.tile, drawnAt: date.addingTimeInterval(-0.001)), sourceLocation: sourceLocation)
        #expect(!archives.redraws(Self.tile, drawnAt: date), sourceLocation: sourceLocation)
        #expect(archives.holds(Self.tile, deepest: 15), sourceLocation: sourceLocation)
    }

    /// Puts the newer build of Slovenia, installed at ``installedLater``, in
    /// place of the older, and answers when that was.
    private func update(in directory: URL) throws -> Date {
        archives.replace(with: [try area(in: directory)])
        let before = Date()
        archives.replace(with: [try area(in: directory, build: Self.newer, installedAt: Self.installedLater)])
        let replaced = try #require(regionArrival)
        #expect(replaced >= before && replaced <= Date())
        return replaced
    }

    @Test("an area opened at launch arrived when it was installed, and so does one installed beside it")
    func opened() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            archives.replace(with: [try area(in: directory)])
            expectArrival(Self.installed)

            archives.replace(with: [
                try area(in: directory),
                try area(in: directory, id: "AT", installedAt: Self.installedLater),
            ])
            expectArrival(Self.installedLater)

            archives.replace(with: [try area(in: directory)])
            expectArrival(Self.installed)
        }
    }

    @Test("an update arrived when it took the older build's place, and keeps that date through later openings")
    func updated() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let replaced = try update(in: directory)
            expectArrival(replaced)

            // Opened again for a change to another area, whose files are older.
            archives.replace(with: [
                try area(in: directory, build: Self.newer, installedAt: Self.installedLater),
                try area(in: directory, id: "AT"),
            ])
            expectArrival(replaced)
        }
    }

    @Test("a file the build gained arrived when it was installed, not when the rest of the area was")
    func gainedAFile() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            archives.replace(with: [try area(in: directory, opening: [.basemap])])
            #expect(regionArrival == nil)
            expectTiles(from: Self.installed)

            archives.replace(with: [try area(in: directory, installedAt: Self.installedLater)])
            expectArrival(Self.installedLater)
        }
    }

    @Test("a file the build gained since an update arrived after the update did")
    func gainedAFileSinceAnUpdate() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let replaced = try update(in: directory)
            let gained = replaced.addingTimeInterval(60)
            archives.replace(with: [try area(in: directory, build: Self.newer, installedAt: gained)])
            expectArrival(gained)
        }
    }

    /// The device can refuse to read a file for a while, and the area is
    /// opened again once it allows it. An area whose row gives a file up is
    /// opened without it in the same way.
    @Test("an update whose files would not open for a while arrived no earlier once they do", arguments: [
        [OfflineCountryManifest.Role.basemap], [.routing],
    ])
    func unopenableForAWhile(_ refused: [OfflineCountryManifest.Role]) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let replaced = try update(in: directory)

            if refused == [.basemap] {
                archives.replace(with: [])
                #expect(!archives.redraws(Self.tile, drawnAt: .distantPast))
                #expect(!archives.holds(Self.tile, deepest: 15))
            } else {
                archives.replace(with: [
                    try area(in: directory, build: Self.newer, installedAt: Self.installedLater, opening: [.basemap]),
                ])
                expectTiles(from: replaced)
            }
            #expect(regionArrival == nil)

            archives.replace(with: [try area(in: directory, build: Self.newer, installedAt: Self.installedLater)])
            expectArrival(replaced)
        }
    }

    @Test("a deleted area answers for nothing, and one downloaded again arrived with its new install")
    func deleted() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let replaced = try update(in: directory)
            archives.replace(with: [])
            #expect(regionArrival == nil)
            #expect(!archives.redraws(Self.tile, drawnAt: .distantPast))
            #expect(!archives.holds(Self.tile, deepest: 15))

            let again = replaced.addingTimeInterval(60)
            archives.replace(with: [try area(in: directory, build: Self.newer, installedAt: again)])
            expectArrival(again)
        }
    }
}
