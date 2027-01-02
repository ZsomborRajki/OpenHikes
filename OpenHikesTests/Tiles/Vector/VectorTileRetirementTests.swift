//
//  VectorTileRetirementTests.swift
//  OpenHikesTests
//
//  `TileCache` drawing from archives the tile server no longer has: a 410
//  has the manifest read again and the tile drawn from what it names now,
//  rather than from the raster server, and a tile drawn before the move
//  is drawn again. The server answers 410 for every archive the test has
//  not made live.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import Testing
import UIKit

@Suite("Vector tiles: a retired archive")
struct VectorTileRetirementTests {
    private let key = "osm/14/8800/5700"
    private let vectorHost = VectorTileServerFixture.vectorHost
    private let rasterHost = VectorTileServerFixture.rasterHost
    private let server = VectorTileServerFixture.server

    /// Archives drawn from `planet-old`, with `extras-old` where `extras`,
    /// whose manifest reads answer `answer`.
    private func archives(
        answer: VectorTileArchiveManifest?,
        extras: Bool = false
    ) throws -> (VectorTileArchives, StubTileServer) {
        let first = VectorTileArchiveManifest.fixture(
            revision: 1, basemap: "planet-old", extras: extras ? "extras-old" : nil
        )
        let tiles = StubTileServer(manifest: answer)
        let archives = VectorTileArchives(
            source: try #require(first.source(on: server)),
            providerIDs: ["osm"],
            server: server,
            manifests: try tiles.manifests()
        )
        return (archives, tiles)
    }

    /// The tile server draws land from the archives in `live` and answers
    /// 410 for any other; the raster server answers with a raster tile.
    private func serve(_ live: Set<String>) {
        let host = vectorHost
        let land = StubTileProtocol.Response(data: VectorTileFixture.landTile)
        StubTileProtocol.respond { url in
            guard url.host() == host else { return .tile() }
            let archive = url.pathComponents.dropFirst().first ?? ""
            return live.contains(archive) ? land : .status(410)
        }
    }

    private var paths: [String] { StubTileProtocol.requests.compactMap { $0.url?.path } }
    private var hosts: [String?] { StubTileProtocol.requests.map { $0.url?.host() } }

    private func isDrawn(_ image: UIImage?) -> Bool {
        image?.cgImage?.width == VectorTileRasterizer.pixelSize
    }

    @Test("a basemap the server no longer has is drawn from the one the manifest names now, not the raster server")
    func retiredBasemapMoves() async throws {
        let (archives, tiles) = try archives(answer: .fixture(revision: 2, basemap: "planet-new"))
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        serve(["planet-new"])

        #expect(isDrawn(await stub.cache.loadTile(forKey: key)))

        #expect(paths == ["/planet-old/14/8800/5700.mvt", "/planet-new/14/8800/5700.mvt"])
        #expect(tiles.manifestReads == 1)
        #expect(stub.isBrowsed(key))
    }

    /// A manifest that cannot be read, or that still names the archive, has
    /// nothing better to offer, and the tile is the raster server's as a
    /// refused one is. The next tile asks the archive again, and does not
    /// read the manifest within the minute.
    @Test("a retired basemap the manifest names nothing newer for falls back to the raster server", arguments: [
        nil, VectorTileArchiveManifest.fixture(revision: 1, basemap: "planet-old"),
    ])
    func retiredBasemapFallsBack(answer: VectorTileArchiveManifest?) async throws {
        let (archives, tiles) = try archives(answer: answer)
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        serve([])

        let image = try #require(await stub.cache.loadTile(forKey: key))
        _ = await stub.cache.loadTile(forKey: "osm/14/8801/5700")

        #expect(!isDrawn(image))
        #expect(hosts == [vectorHost, rasterHost, vectorHost, rasterHost])
        #expect(tiles.manifestReads == 1)
    }

    /// A manifest that could not be read is the server failing, not an
    /// archive with no successor: the raster server's tile would replace
    /// the hiker's coverage for a week.
    @Test("a saved tile whose basemap is gone stays the tile while the manifest cannot be read")
    func retiredBasemapKeepsASavedTile() async throws {
        let (archives, tiles) = try archives(answer: nil)
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        serve([])
        let file = stub.savedFile(for: key)
        try stub.place(in: file, agedByDays: 8)
        let storedAt = { try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date }
        let placedAt = try storedAt()

        #expect(await stub.cache.loadTile(forKey: key) != nil, "the saved copy")
        #expect(hosts == [vectorHost], "no raster request")
        #expect(tiles.manifestReads == 1)
        #expect(try storedAt() == placedAt, "not written over")
        #expect(stub.cache.freshDiskImage(forKey: key) == nil, "still due")
    }

    @Test("extras the server no longer has are drawn from the ones the manifest names now, and the tile is whole")
    func retiredExtrasMove() async throws {
        let (archives, tiles) = try archives(
            answer: .fixture(revision: 2, basemap: "planet-old", extras: "extras-new"),
            extras: true
        )
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        serve(["planet-old", "extras-new"])

        #expect(isDrawn(await stub.cache.loadTile(forKey: key)))

        #expect(Set(paths.prefix(2)) == ["/planet-old/14/8800/5700.mvt", "/extras-old/14/8800/5700.mvt"])
        #expect(Array(paths.dropFirst(2)) == ["/extras-new/14/8800/5700.mvt"], "the basemap's tile is kept")
        #expect(tiles.manifestReads == 1)
        #expect(stub.isBrowsed(key), "filed, so drawn with its extras")
    }

    /// The basemap is read before the extras are waited on, so bytes that
    /// cannot be read fall back at once: the extras' 410 has no manifest
    /// read, and no retry, held in front of a tile they cannot help.
    @Test("an unreadable basemap falls back without waiting on extras the server no longer has")
    func unreadableBasemapSkipsRetiredExtras() async throws {
        let (archives, tiles) = try archives(
            answer: .fixture(revision: 2, basemap: "planet-old", extras: "extras-new"),
            extras: true
        )
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        let host = vectorHost
        StubTileProtocol.respond { url in
            guard url.host() == host else { return .tile() }
            return url.path.hasPrefix("/planet-old") ? .undecodable() : .status(410)
        }

        let image = try #require(await stub.cache.loadTile(forKey: key))

        #expect(!isDrawn(image), "the raster server's tile")
        #expect(tiles.manifestReads == 0, "the extras' 410 was never waited on")
        #expect(!paths.contains("/extras-new/14/8800/5700.mvt"))
    }

    @Test("a tile drawn before the archives moved is drawn again from the new ones")
    func tileDrawnBeforeAMoveIsRedrawn() async throws {
        let (archives, _) = try archives(answer: .fixture(revision: 2, basemap: "planet-new"))
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        serve(["planet-old", "planet-new"])
        #expect(isDrawn(await stub.cache.loadTile(forKey: key)))
        #expect(stub.cache.memoryImage(forKey: key) != nil, "precondition: current")

        await archives.refresh()?.value

        #expect(stub.cache.memoryImage(forKey: key) == nil, "no longer current")
        #expect(isDrawn(await stub.cache.loadTile(forKey: key)))
        #expect(paths == ["/planet-old/14/8800/5700.mvt", "/planet-new/14/8800/5700.mvt"])
    }

    /// The manifest is read as the app comes to the front, while the first
    /// screen of tiles is asked for, so a tile of the old build can land
    /// after the move to the new one. With `extras` the tile lacks them, as
    /// one that is filed nowhere does.
    @Test("a tile whose archives moved while it was on its way is shown and filed nowhere", arguments: [false, true])
    func tileLandingAfterAMoveIsNotFiled(withoutItsExtras: Bool) async throws {
        let (archives, _) = try archives(answer: nil, extras: withoutItsExtras)
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        let land = StubTileProtocol.Response(data: VectorTileFixture.landTile)
        StubTileProtocol.respond { $0.path.hasPrefix("/extras") ? .status(503) : land }
        StubTileProtocol.holdResponses()

        async let landing = stub.cache.loadTile(forKey: key)
        await StubTileProtocol.waitForRequest(count: withoutItsExtras ? 2 : 1)
        archives.adopt(.fixture(revision: 2, basemap: "planet-new"))
        // As the launch's own archives tell the cache of a move.
        stub.cache.notifyInteractiveFetchUnblocked()
        StubTileProtocol.releaseResponses()

        #expect(isDrawn(await landing), "better than an empty square")
        #expect(stub.cache.memoryImage(forKey: key) == nil, "not current")
        #expect(!stub.isBrowsed(key))
        #expect(isDrawn(await stub.cache.loadTile(forKey: key)))
        #expect(paths.last == "/planet-new/14/8800/5700.mvt")
        #expect(stub.isBrowsed(key), "the new archive's tile is the tile")
    }

    /// Most reads of the manifest name the archives drawn from already.
    @Test("a tile on its way while a read of the manifest moves nothing is filed")
    func tileLandingAfterAReadThatMovedNothingIsFiled() async throws {
        let (archives, _) = try archives(answer: nil)
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        StubTileProtocol.respond { _ in .init(data: VectorTileFixture.landTile) }
        StubTileProtocol.holdResponses()

        async let landing = stub.cache.loadTile(forKey: key)
        await StubTileProtocol.waitForRequest(count: 1)
        archives.adopt(.fixture(revision: 2, basemap: "planet-old"))
        StubTileProtocol.releaseResponses()

        #expect(isDrawn(await landing))
        #expect(stub.cache.memoryImage(forKey: key) != nil)
        #expect(stub.isBrowsed(key))
    }

    /// The raster tile stood in for what the old archive had not, and the
    /// new one may have it.
    @Test("a raster tile that stood in for an archive that moved meanwhile is filed nowhere either")
    func rasterTileLandingAfterAMoveIsNotFiled() async throws {
        let (archives, _) = try archives(answer: nil)
        let stub = TileSandbox(scripted: true, vectorArchives: archives)
        defer { stub.tearDown() }
        let host = rasterHost
        StubTileProtocol.respond { url in
            guard url.host() == host else { return .status(204) }
            archives.adopt(.fixture(revision: 2, basemap: "planet-new"))
            return .tile()
        }

        #expect(await stub.cache.loadTile(forKey: key) != nil)

        #expect(hosts == [vectorHost, rasterHost])
        #expect(!stub.isBrowsed(key))
    }
}
