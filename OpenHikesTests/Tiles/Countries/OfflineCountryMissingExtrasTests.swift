//
//  OfflineCountryMissingExtrasTests.swift
//  OpenHikesTests
//
//  A downloaded country's tile whose extras are on the device and could not be
//  had: the basemap is drawn and shown, and it is not the tile. The responses
//  are `StubTileProtocol`'s, which is process-wide, so the suite is serialized.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Synchronization
import Testing
import UIKit

/// The heights' server, which runs `whileOut` before it answers a request.
nonisolated private final class SlowHeights: TrailCellFetching {
    let whileOut = Mutex<(@Sendable () -> Void)?>(nil)
    private let database: StubTrailCellDatabase

    init(_ database: StubTrailCellDatabase) {
        self.database = database
    }

    @concurrent
    func fetch(cellsNamed names: [String]) async throws -> TrailCellFetch {
        whileOut.withLock { $0 }?()
        return try await database.fetch(cellsNamed: names)
    }
}

@Suite("Offline countries: a tile without its extras", .serialized)
struct OfflineCountryMissingExtrasTests {
    nonisolated enum Extras: CaseIterable, Sendable {
        /// The country's record lists no file of them.
        case unlisted
        /// The file has no tile there: nothing to add.
        case noTile
        /// The file did not open, and starts below the tile's zoom.
        case deeperOnly
        case held
        /// The record lists the file, and it did not open.
        case unopened
        /// The file's tile does not unpack.
        case unreadable
        /// The file's tile unpacks and is no vector tile.
        case undecodable

        static let whole: [Self] = [.unlisted, .noTile, .deeperOnly, .held]
        static let missing: [Self] = [.unopened, .unreadable, .undecodable]
    }

    /// Zoom 14's tile south of Ljubljana, inside the fixture's Slovenia.
    nonisolated private static let inside = VectorTileAddress(z: 14, x: 8851, y: 5826)
    nonisolated private static let deeper = VectorTileAddress(z: 15, x: inside.x * 2, y: inside.y * 2)
    /// Before any tile here is drawn, so that opening the country again is not
    /// what has one drawn again.
    nonisolated private static let installed = Date(timeIntervalSinceReferenceDate: 0)
    /// One map without relief and one with it, whose heights are on the device.
    nonisolated private static let maps = [TileProvider.openStreetMap.id, TileProvider.openHikesTerrain.id]

    private let rasterURL = VectorTileServerFixture.rasterURL("tile.png")

    private var source: VectorTileSource {
        var withExtras = VectorTileServerFixture.source
        withExtras.extras = .init(archiveURL: VectorTileServerFixture.server.appending(path: "extras"), minimumZ: 14)
        return withExtras
    }

    /// Level ground under the tile.
    private static var ground: [ElevationSquare: ElevationSquareFile?] {
        ReliefFixture.squares(under: inside) { _, _ in 300 }
    }

    private var relief: ReliefSquares {
        ReliefSquares(library: ElevationSquareLibrary(
            database: StubTrailCellDatabase(),
            downloads: StubDownloadedSquares(Self.ground.compactMapValues { $0?.encoded() }),
            directory: nil
        ))
    }

    private static func key(_ map: String, _ tile: VectorTileAddress = inside) -> String {
        "\(map)/\(tile.z)/\(tile.x)/\(tile.y)"
    }

    /// The file of extras, or `nil` for a country with none listed.
    private static func file(_ extras: Extras) -> Data? {
        let elsewhere = VectorTileAddress(z: inside.z, x: inside.x + 1, y: inside.y)
        let land = VectorTileFixture.landTile
        return switch extras {
        case .unlisted:
            nil
        case .noTile:
            OfflineCountryFixture.archive([elsewhere: land], maximumZoom: inside.z)
        case .held, .unopened, .deeperOnly:
            OfflineCountryFixture.archive([inside: land], maximumZoom: inside.z)
        case .unreadable:
            OfflineCountryFixture.archive([inside: land], maximumZoom: inside.z, tileCompression: .gzip)
        case .undecodable:
            OfflineCountryFixture.archive([inside: Data("no tile".utf8)], maximumZoom: inside.z)
        }
    }

    /// Slovenia with its basemap whole and its extras as `extras` has them.
    private static func slovenia(_ extras: Extras, in directory: URL) throws -> OfflineCountryArchives.Country {
        let basemap = OfflineCountryFixture.archive([inside: VectorTileFixture.landTile], maximumZoom: inside.z)
        let extrasFile = file(extras)
        var files: [OfflineCountryManifest.Role: Data] = [.basemap: basemap]
        var country = OfflineCountryFixture.country(bytes: basemap, extras: extrasFile)
        switch extras {
        case .unopened:
            break
        case .deeperOnly:
            for index in country.files.indices where country.files[index].role == .extras {
                country.files[index].minimumZoom = inside.z + 1
                country.files[index].maximumZoom = inside.z + 1
            }
        case .unlisted, .noTile, .held, .unreadable, .undecodable:
            files[.extras] = extrasFile
        }
        return try OfflineCountryFixture.opened(country, holding: files, in: directory, installedAt: installed)
    }

    /// A cache with no signal over the country `opening` gives, handed to
    /// `body` with its archives.
    private func withCountry(
        _ opening: (URL) throws -> OfflineCountryArchives.Country,
        _ body: (TileSandbox, OfflineCountryArchives, URL) async throws -> Void
    ) async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            archives.replace(with: [try opening(directory)])
            let stub = TileSandbox(
                reachable: false,
                vectorSource: source,
                countryArchives: archives,
                relief: relief
            )
            try await body(stub, archives, directory)
        }
    }

    @Test("a tile whose extras could not be had is shown, and filed nowhere", arguments: Extras.missing, maps)
    func missingExtras(_ extras: Extras, map: String) async throws {
        try await withCountry { try Self.slovenia(extras, in: $0) } _: { stub, _, _ in
            let key = Self.key(map)

            let image = try #require(await stub.cache.loadTile(forKey: key, url: rasterURL))

            #expect(image.cgImage?.width == VectorTileRasterizer.pixelSize, "the map draws the basemap")
            #expect(stub.cache.memoryImage(forKey: key) != nil)
            #expect(!stub.isBrowsed(key) && !stub.isSaved(key))
        }
    }

    @Test("a tile with its extras, or with none to have, is filed", arguments: Extras.whole, maps)
    func wholeTile(_ extras: Extras, map: String) async throws {
        try await withCountry { try Self.slovenia(extras, in: $0) } _: { stub, _, _ in
            let key = Self.key(map)

            _ = try #require(await stub.cache.loadTile(forKey: key, url: rasterURL))

            #expect(stub.isBrowsed(key))
        }
    }

    @Test("once the extras open, the tile is drawn again with them when its memory entry lapses")
    func drawnAgain() async throws {
        try await withCountry { try Self.slovenia(.unopened, in: $0) } _: { stub, archives, directory in
            let key = Self.key(TileProvider.openStreetMap.id)
            _ = try #require(await stub.cache.loadTile(forKey: key, url: rasterURL))
            #expect(!stub.isBrowsed(key), "precondition: drawn without its extras")

            let lapsed = Date(timeIntervalSinceNow: TileCache.staleCoverageRecheckInterval + 1)
            #expect(stub.cache.memoryImage(forKey: key, referenceDate: lapsed) == nil)
            archives.replace(with: [try Self.slovenia(.held, in: directory)])
            _ = try #require(await stub.cache.loadTile(forKey: key, url: rasterURL))

            #expect(stub.isBrowsed(key))
        }
    }

    /// A tile of a map with relief can wait on its heights for seconds, long
    /// enough for the extras to open behind it.
    @Test("a tile drawn from before its extras opened does not outlast their opening")
    func extrasOpenDuringTheLoad() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let archives = OfflineCountryArchives()
            archives.replace(with: [try Self.slovenia(.unopened, in: directory)])
            let opened = try Self.slovenia(.held, in: directory)
            let heights = SlowHeights(ReliefFixture.library(holding: Self.ground).database)
            let stub = TileSandbox(
                scripted: true,
                vectorSource: source,
                countryArchives: archives,
                relief: ReliefSquares(library: ElevationSquareLibrary(database: heights, directory: nil))
            )
            defer { stub.tearDown() }
            let cache = stub.cache
            heights.whileOut.withLock { action in
                action = {
                    archives.replace(with: [opened])
                    cache.notifyInteractiveFetchUnblocked()
                }
            }
            let key = Self.key(TileProvider.openHikesTerrain.id)

            _ = try #require(await cache.loadTile(forKey: key, url: rasterURL))
            #expect(!stub.isBrowsed(key), "precondition: drawn without its extras")
            #expect(cache.memoryImage(forKey: key) == nil, "the redraw the opening asks for loads it again")
            _ = try #require(await cache.loadTile(forKey: key, url: rasterURL))

            #expect(stub.isBrowsed(key))
            #expect(StubTileProtocol.requests.isEmpty)
        }
    }

    /// Zoom 15 has extras of its own, which a country has only where it was
    /// downloaded with *Extra Detail*.
    @Test("zoom 15 is short of its extras only where the country was downloaded with them", arguments: [true, false])
    func detailExtras(hasDetail: Bool) async throws {
        let land = VectorTileFixture.landTile
        let basemap = OfflineCountryFixture.archive([Self.inside: land], maximumZoom: Self.inside.z)
        let zoom15 = OfflineCountryFixture.archive([Self.deeper: land], maximumZoom: 15, minimumZoom: 15)
        var files: [OfflineCountryManifest.Role: Data] = [.basemap: basemap, .extras: basemap]
        if hasDetail { files[.detail] = zoom15 }
        try await withCountry { directory in
            let opened = try OfflineCountryFixture.opened(
                OfflineCountryFixture.country(bytes: basemap, extras: basemap, detail: zoom15, detailExtras: zoom15),
                holding: files,
                in: directory
            )
            var record = opened.record
            record.hasDetail = hasDetail
            return OfflineCountryArchives.Country(record: record, archives: opened.archives)
        } _: { stub, _, _ in
            let key = Self.key(TileProvider.openStreetMap.id, Self.deeper)

            _ = try #require(await stub.cache.loadTile(forKey: key, url: rasterURL))

            #expect(stub.isBrowsed(key) == !hasDetail)
        }
    }
}
