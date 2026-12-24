//
//  TileServerManifestReaderTests.swift
//  OpenHikesTests
//
//  The launch's one reader of the tile server's manifest: how often it asks,
//  for whom, and what it keeps of an answer. The map and the sets of squares
//  share a reader here, as they do in a launch.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile server manifest reader")
struct TileServerManifestReaderTests {
    private typealias Squares = SquareArchiveServerTests

    private static let trailsName = "trails1_550_796"
    private static let hour = TileServerManifestReader.readInterval

    /// What these launches bundle, and what the server lists after it.
    private static let first = TileServerManifest(
        map: .fixture(revision: 1, basemap: "planet-a"),
        squares: [.routing: [Squares.current], .trails: [Squares.trails]]
    )
    private static let second = TileServerManifest(
        map: .fixture(revision: 2, basemap: "planet-b"),
        squares: [.routing: [Squares.next], .trails: [Squares.laterTrails]]
    )

    private static func server(_ manifest: TileServerManifest?) -> StubTileServer {
        StubTileServer(["manifest.json": [StubTileServer.manifest(manifest)]])
    }

    /// The map as a launch that bundles ``first`` draws it.
    private static func map(
        reading manifests: TileServerManifestReader,
        mayAsk: @escaping @Sendable () -> Bool = { true }
    ) throws -> VectorTileArchives {
        try #require(VectorTileArchives(
            providerIDs: ["osm"], bundled: first.map, manifests: manifests, file: nil, mayAsk: mayAsk
        ))
    }

    private static func basemap(of map: VectorTileArchives) -> String? {
        map.source(for: "osm")?.archiveURL.lastPathComponent
    }

    private static func squares(
        _ set: SquareArchive,
        _ tiles: StubTileServer,
        reading manifests: TileServerManifestReader,
        mayReadManifest: @escaping @Sendable () -> Bool = { true }
    ) -> SquareArchiveServer {
        SquareArchiveServer(
            set: set,
            manifests: manifests,
            mayReadManifest: mayReadManifest,
            requestTimeout: TrailCellLibrary.requestTimeout,
            transport: tiles.transport
        )
    }

    // MARK: - How often

    /// A read that failed counts as one that did not, or a server in trouble
    /// would be asked by every tile and every search.
    @Test("the manifest is read again an hour after a read, one that failed too, and not before", arguments: [
        true, false,
    ])
    func aReadIsGoodForAnHour(answers: Bool) async throws {
        let clock = Squares.Clock()
        let tiles = Self.server(answers ? Self.second : nil)
        let manifests = try tiles.manifests(bundled: Self.first, now: clock.read)

        await manifests.read(unlessReadWithin: Self.hour) { true }
        #expect(manifests.newest == (answers ? Self.second : Self.first))
        #expect(manifests.lastReadFailed == !answers)
        clock.advance(by: Self.hour - .seconds(1))
        await manifests.read(unlessReadWithin: Self.hour) { true }
        #expect(tiles.manifestReads == 1)

        clock.advance(by: .seconds(1))
        await manifests.read(unlessReadWithin: Self.hour) { true }
        #expect(tiles.manifestReads == 2)
        #expect(tiles.requests.allSatisfy { $0.cachePolicy == .reloadRevalidatingCacheData })
        #expect(tiles.requests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == TileCache.userAgent })
    }

    @Test("the read the map makes as the app comes to the front serves every set, until it makes the next")
    func theMapsReadServesTheSquares() async throws {
        let clock = Squares.Clock()
        let tiles = Self.server(Self.second)
        let manifests = try tiles.manifests(bundled: Self.first, now: clock.read)
        let map = try Self.map(reading: manifests)
        #expect(Self.basemap(of: map) == "planet-a", "drawn before any read")

        await map.refresh()?.value
        #expect(Self.basemap(of: map) == "planet-b")
        for (set, name) in [SquareArchive.routing: Squares.tileName, .trails: Self.trailsName] {
            _ = try? await Self.squares(set, tiles, reading: manifests).fetch(cellsNamed: [name])
            let archive = try #require(Self.second.archive(of: set))
            #expect(tiles.paths.last?.hasPrefix(archive) == true)
        }
        await map.refresh()?.value
        #expect(tiles.manifestReads == 1)

        clock.advance(by: Self.hour)
        await map.refresh()?.value
        #expect(tiles.manifestReads == 2)
    }

    @Test("a manifest read for a search moves the map when the app next comes to the front, without another read")
    func aSearchsReadMovesTheMap() async throws {
        let tiles = Self.server(Self.second)
        let manifests = try tiles.manifests(bundled: Self.first)
        let map = try Self.map(reading: manifests)

        _ = try? await Self.squares(.trails, tiles, reading: manifests).fetch(cellsNamed: [Self.trailsName])
        await manifests.read(unlessReadWithin: Self.hour) { false }
        #expect(manifests.served == Self.second, "read for the search")
        await map.refresh()?.value

        #expect(Self.basemap(of: map) == "planet-b")
        #expect(tiles.manifestReads == 1)
    }

    /// A manifest that still names a retired archive is not mended by asking
    /// again at once, whoever found it retired.
    @Test("retired archives have the manifest read once a minute at most, by the map and every set together")
    func retiredArchivesShareTheMinute() async throws {
        let clock = Squares.Clock()
        let tiles = Self.server(Self.first)
        tiles.answer(Squares.tilePath(Squares.current), with: [.init(status: 410)])
        tiles.answer("\(Squares.trails.name)/11/796/550.bin", with: [.init(status: 410)])
        let manifests = try tiles.manifests(bundled: Self.first, now: clock.read)
        let map = try Self.map(reading: manifests)
        let old = try #require(map.source(for: "osm"))
        let routing = Self.squares(.routing, tiles, reading: manifests)
        let trails = Self.squares(.trails, tiles, reading: manifests)
        // Whether each of the three moved on from its retired archive.
        func storm() async throws -> [Bool] {
            async let tile = map.moved(from: old, for: "osm")
            async let region = routing.fetch(cellsNamed: [Squares.tileName])
            async let search = trails.fetch(cellsNamed: [Self.trailsName])
            return try await [tile, region.manifest == .complete, search.manifest == .complete]
        }

        #expect(try await storm() == [false, false, false])
        #expect(try await storm() == [false, false, false])
        #expect(tiles.manifestReads == 1, "within the minute")

        tiles.answer("manifest.json", with: [StubTileServer.manifest(Self.second)])
        tiles.answer(Squares.tilePath(Squares.next), with: [.init(status: 204)])
        tiles.answer("\(Squares.laterTrails.name)/11/796/550.bin", with: [.init(status: 204)])
        clock.advance(by: TileServerManifestReader.retiredReadInterval)
        #expect(try await storm() == [true, true, true])
        #expect(await map.moved(from: old, for: "osm"))
        #expect(tiles.manifestReads == 2)
    }

    // MARK: - For whom

    /// In Low Data Mode the map and the relief may not ask, and a hiker's own
    /// search may.
    @Test("a caller that may not ask starts no read, and leaves it to the next that may")
    func aRefusalIsNotARead() async throws {
        let tiles = Self.server(Self.second)
        tiles.answer(Squares.tilePath(Squares.current), with: [.init(status: 204)])
        let manifests = try tiles.manifests(bundled: Self.first)
        let map = try Self.map(reading: manifests) { false }
        let relief = Self.squares(.routing, tiles, reading: manifests) { false }

        await map.refresh()?.value
        #expect(manifests.lastReadFailed)
        #expect(try await relief.fetch(cellsNamed: [Squares.tileName]).manifest == .complete, "of the archive held")
        #expect(tiles.manifestReads == 0)

        _ = try? await Self.squares(.trails, tiles, reading: manifests).fetch(cellsNamed: [Self.trailsName])
        await manifests.read(unlessReadWithin: Self.hour) { false }
        #expect(tiles.manifestReads == 1)
        #expect(manifests.newest == Self.second)
    }

    @Test("of two callers at once, the one that may ask joins no refusal, and the other starts no read of its own")
    func aRefusalIsNeverJoined() async throws {
        let held = HeldRequest("manifest.json")
        let tiles = Self.server(Self.second)
        let manifests = try tiles.manifests(holding: held)

        #expect(manifests.startRead(unlessReadWithin: Self.hour) { false } == nil)
        let allowed = try #require(manifests.startRead(unlessReadWithin: Self.hour) { true })
        #expect(manifests.startRead(unlessReadWithin: Self.hour) { false } == allowed, "the read under way")
        held.release()
        await allowed.value

        #expect(tiles.manifestReads == 1)
        #expect(manifests.newest == Self.second)
    }

    // MARK: - What is kept

    @Test("a manifest older than the one held is not taken")
    func anOlderManifestIsNotTaken() async throws {
        let tiles = Self.server(Self.first)
        let manifests = try tiles.manifests(bundled: Self.second)

        await manifests.read(unlessReadWithin: Self.hour) { true }

        #expect(tiles.manifestReads == 1)
        #expect(manifests.newest == Self.second)
        #expect(manifests.served == nil)
    }

    /// No list for the trail graph, one this build cannot decode, and a
    /// document of a version it does not read, which leaves everything as it is
    /// and is not what the next one has to be newer than.
    @Test("a set the newest manifest has no readable list for keeps the one held, and stops nobody else", arguments: [
        (#""version": 1"#, true),
        (#""version": 1, "routing": [{"name": "routing-20270101-00"}]"#, true),
        (#""version": 2, "routing": []"#, false),
    ])
    func aSetWithNoReadableListKeepsItsOwn(lists: String, readsTheRest: Bool) async throws {
        let document = """
        {
            \(lists),
            "revision": 2,
            "basemaps": [{"name": "planet-b", "schema": \(OfflineCountryManifest.readableSchema), "maximumZoom": 15}],
            "extras": [],
            "trails": [{"name": "\(Squares.laterTrails.name)", "generation": 1, "zoom": 11}]
        }
        """
        let manifests = try StubTileServer(["manifest.json": [.ok(Data(document.utf8))]]).manifests(bundled: Self.first)
        let map = try Self.map(reading: manifests)

        await map.refresh()?.value

        #expect(manifests.newest?.map.revision == (readsTheRest ? 2 : 1))
        #expect(manifests.newest?.archive(of: .routing) == Squares.current.name)
        #expect(manifests.newest?.archive(of: .trails) == (readsTheRest ? Squares.laterTrails : Squares.trails).name)
        #expect(Self.basemap(of: map) == (readsTheRest ? "planet-b" : "planet-a"))
    }
}
