//
//  TileInvalidationTests.swift
//  OpenHikesTests
//
//  What a deletion does to the loads under way beside it. One the hiker asked
//  for turns away the loads of the tiles it takes, so that none can put a
//  deleted tile back, and no other load. What a launch deletes on its own turns
//  none away, the fetch of a tile it took included.
//
//  A map card's requests and a downloaded country's tile are held to the same
//  in `TilePreviewRendererTests` and `OfflineCountryTerrainMapTests`.
//
//  Serialized because `StubTileProtocol`'s response script is process-wide,
//  for the same reason `TileTransportTests` is.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@Suite("Tile invalidation", .serialized)
struct TileInvalidationTests {
    nonisolated private static let osm = TileProvider.openStreetMap.id

    nonisolated static func osmKey(_ index: Int) -> String {
        "\(osm)/14/\(index)/5000@2.0"
    }

    nonisolated private static func retiredKey(_ index: Int) -> String {
        "stadia_outdoors/14/\(index)/5000@2.0"
    }

    /// A day past the age at which a saved tile is due a refresh, and a browsed
    /// one goes.
    nonisolated private static let pastItsAge: Double = 8

    private func url() -> URL {
        guard let url = URL(string: "https://tiles.example.invalid/14/99/5000.png") else {
            preconditionFailure("Invalid test URL")
        }
        return url
    }

    /// Starts a fetch and returns once its request is genuinely on the wire
    /// and parked, so what follows races a real in-flight response rather than
    /// a hoped-for one.
    private func heldFetch(of key: String, from cache: TileCache) async -> Task<TileImage?, Never> {
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let load = Task { await cache.loadTile(forKey: key, url: url()) }
        await StubTileProtocol.waitForRequest()
        return load
    }

    // MARK: Trimming the browsing cache

    /// The saving. A trim runs at launch while the first draw pass is already
    /// fetching, and the tiles it takes have nothing to do with the ones being
    /// asked for — so those bytes have to survive it.
    @Test("trimming unrelated tiles keeps an in-flight fetch's bytes")
    func trimKeepsAnUnrelatedInFlightFetch() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache

        let residue = (0..<3).map { Self.osmKey($0) }
        for key in residue { try stub.browse(key: key) }

        let fetched = Self.osmKey(9)
        let load = await heldFetch(of: fetched, from: cache)

        let freed = await offMain { cache.trimCache(claimedBy: [], limit: 1) }
        #expect(freed > 0, "the fixture only means anything if the trim really deleted something")
        for key in residue {
            #expect(!stub.isBrowsed(key), "and took every unclaimed tile it found")
        }

        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image != nil, "an unrelated deletion must not discard a correct response")
        #expect(stub.isBrowsed(fetched), "and the bytes are filed rather than paid for twice")
        #expect(cache.memoryImage(forKey: fetched) != nil)
    }

    /// Nobody asked for the tile to go, so the fresh copy of it is kept. The
    /// tile on the disk is one a deleted hike left behind, past its age: the
    /// one kind the map fetches while a file of it is there to trim.
    @Test("trimming a tile while the map refreshes it keeps the fresh copy, and counts it")
    func trimLeavesTheFreshCopyOfTheTileItTook() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache

        let fetched = Self.osmKey(0)
        try stub.place(in: stub.savedFile(for: fetched), agedByDays: Self.pastItsAge)
        let load = await heldFetch(of: fetched, from: cache)

        let freed = await offMain { cache.trimCache(claimedBy: [], limit: 1) }
        #expect(freed == TileStore.tileByteCount, "the trim has to have taken this tile for the race to exist")
        #expect(!stub.isSaved(fetched))

        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image != nil, "the map gets the tile it asked for")
        #expect(cache.memoryImage(forKey: fetched) != nil)
        #expect(stub.isSaved(fetched), "and the bytes are filed rather than paid for twice")
        let usage = await offMain { cache.diskUsage(claimedBy: []) }
        #expect(usage.unclaimed == TileStore.tileByteCount, "where the next trim finds it")
    }

    // MARK: A retired map's tiles

    /// The sweep of a map the app no longer has runs at launch, beside the
    /// first draw pass's fetches.
    @Test("removing a retired map's tiles keeps an unrelated in-flight fetch's bytes")
    func retiredSweepKeepsAnUnrelatedInFlightFetch() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache

        let retired = (0..<3).map { Self.retiredKey($0) }
        for key in retired { try stub.save(key: key) }

        let fetched = Self.osmKey(9)
        let load = await heldFetch(of: fetched, from: cache)

        await offMain { cache.removeTilesOfRetiredMaps() }
        #expect(
            retired.allSatisfy { !stub.isSaved($0) },
            "the fixture only means anything if the sweep deleted something"
        )

        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image != nil, "an unrelated deletion must not discard a correct response")
        #expect(stub.isBrowsed(fetched))
    }

    /// And of a tile the sweep takes, as the trim does. Nothing in the app
    /// fetches a retired map's tile, so one filed here waits for the next
    /// launch's sweep.
    @Test("removing a retired map's tile while it is refreshed keeps the fresh copy")
    func retiredSweepLeavesTheFreshCopyOfTheTileItTook() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache

        let fetched = Self.retiredKey(0)
        try stub.place(in: stub.savedFile(for: fetched), agedByDays: Self.pastItsAge)
        let load = await heldFetch(of: fetched, from: cache)

        await offMain { cache.removeTilesOfRetiredMaps() }
        #expect(!stub.isSaved(fetched), "the sweep has to have taken this tile for the race to exist")

        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image != nil)
        #expect(stub.isSaved(fetched))
    }

    // MARK: A deletion the hiker asks for

    /// Each of them, against a load of one tile that was under way before it.
    nonisolated enum Deletion: CaseIterable {
        case anotherHike
        case cacheWithoutTheTile
        case cacheWithTheTile
        case everything
        case hikeOfTheTile

        var takesTheTile: Bool {
            switch self {
            case .anotherHike, .cacheWithoutTheTile: false
            case .cacheWithTheTile, .everything, .hikeOfTheTile: true
            }
        }

        func run(on cache: TileCache, loading key: String) {
            switch self {
            case .anotherHike: cache.removeTiles(forKeys: (1...3).map { TileInvalidationTests.osmKey($0) })
            case .cacheWithoutTheTile: cache.removeTiles(unclaimedBy: [key])
            case .cacheWithTheTile: cache.removeTiles(unclaimedBy: [])
            case .everything: cache.removeAllTiles()
            case .hikeOfTheTile: cache.removeTiles(forKeys: [key])
            }
        }
    }

    @Test(
        "a deletion turns away the request for a tile it takes, and no other",
        arguments: Deletion.allCases,
        [false, true]
    )
    func deletionDuringARequest(_ deletion: Deletion, refreshingASavedTile isRefresh: Bool) async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache
        let key = Self.osmKey(0)
        if isRefresh { try stub.place(in: stub.savedFile(for: key), agedByDays: Self.pastItsAge) }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let url = url()
        let load = Task {
            isRefresh
                ? await cache.refreshStaleTileResult(forKey: key, url: url)
                : await cache.loadTileResult(forKey: key, url: url)
        }
        await StubTileProtocol.waitForRequest()

        await offMain { deletion.run(on: cache, loading: key) }
        StubTileProtocol.releaseResponses()
        let result = await load.value

        #expect(result.disposition == (deletion.takesTheTile ? .failed : .loaded))
        #expect((cache.memoryImage(forKey: key) == nil) == deletion.takesTheTile)
        #expect((isRefresh ? stub.isSaved(key) : stub.isBrowsed(key)) != deletion.takesTheTile)
        #expect(cache.mutationTokens.withLock { $0.isEmpty }, "a load that has ended leaves nothing behind")
    }

    /// Offline a load that fails waits for a connection, so a saved tile lost to
    /// another hike's deletion would be a hole in the map for the whole walk.
    /// The read's own two steps, because nothing can hold it between them.
    @Test(
        "a deletion turns away the read of a saved tile it takes, and no other",
        arguments: Deletion.allCases,
        [0, pastItsAge]
    )
    func deletionDuringADiskRead(_ deletion: Deletion, agedByDays days: Double) async throws {
        let stub = TileSandbox(reachable: false)
        let cache = stub.cache
        let key = Self.osmKey(0)
        try stub.place(in: stub.savedFile(for: key), agedByDays: days)
        let token = cache.takeToken(forKey: key)
        let isFresh = days == 0
        let fresh = await offMain { cache.freshDiskImage(forKey: key) }
        let stale = try #require(await offMain { cache.durableImage(forKey: key) })
        #expect((fresh != nil) == isFresh)

        let isPublished = await offMain {
            deletion.run(on: cache, loading: key)
            return if let fresh {
                cache.publishDiskTile(fresh, forKey: key, token: token)
            } else {
                cache.publishStaleCoverage(stale, forKey: key, token: token)
            }
        }

        #expect(isPublished != deletion.takesTheTile)
        #expect((cache.memoryImage(forKey: key) == nil) == deletion.takesTheTile)
    }

    @Test("a load that asks no server leaves no token behind, whether it found its tile or not")
    func storedLoadsHandTheirTokensBack() async throws {
        let stub = TileSandbox(reachable: false)
        let cache = stub.cache
        try stub.save(key: Self.osmKey(0))

        #expect(await cache.loadStoredTileResult(forKey: Self.osmKey(0))?.image != nil)
        #expect(await cache.loadStoredTileResult(forKey: Self.osmKey(1))?.image == nil)
        #expect(cache.mutationTokens.withLock { $0.isEmpty })
    }

    @Test("a load begun after its tile was deleted files it, and does not renew the one from before")
    func loadBegunAfterTheDeletion() async throws {
        let stub = TileSandbox()
        let cache = stub.cache
        let key = Self.osmKey(0)
        let fetched = FetchedTile(data: TileStore.tileData, image: try #require(Fixture.tileImage()))
        let before = cache.takeToken(forKey: key)
        await offMain { cache.removeTiles(forKeys: [key]) }
        let after = cache.takeToken(forKey: key)

        #expect(await offMain { !cache.storeFetchedTile(fetched, forKey: key, in: .browsing, token: before) })
        #expect(!stub.isBrowsed(key) && cache.memoryImage(forKey: key) == nil)
        #expect(await offMain { cache.storeFetchedTile(fetched, forKey: key, in: .browsing, token: after) })
        #expect(stub.isBrowsed(key))
    }
}
