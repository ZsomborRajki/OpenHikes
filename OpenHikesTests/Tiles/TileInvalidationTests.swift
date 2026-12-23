//
//  TileInvalidationTests.swift
//  OpenHikesTests
//
//  Which in-flight fetches a deletion is allowed to throw away.
//
//  `TileCache` hands every fetch a token before it awaits the network and
//  re-checks it before filing the bytes, so a response that lands after the
//  tile was deleted cannot put it back. That is the integrity half, and it is
//  not negotiable. The other half is precision: the paths that delete tile
//  *files* one at a time — a cache trim, and the launch sweep of a retired
//  map's tiles — used to bump the global epoch per file, which
//  invalidated every unrelated in-flight fetch once per deleted tile. Trimming
//  five hundred tiles did that five hundred times, and each one is a correct
//  response discarded and asked for again, on whatever radio the hiker is
//  paying for.
//
//  They invalidate the deleted tile's own row now, keyed by the file name that
//  *is* the tile's storage identity. Every test below pins one of the two
//  halves; both have to hold at once, and the interesting failure is a change
//  that buys precision by giving up integrity.
//
//  Serialized because `StubTileProtocol`'s response script is process-wide,
//  for the same reason `TileTransportTests` is.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Tile invalidation", .serialized)
struct TileInvalidationTests {
    nonisolated private static let osm = TileProvider.openStreetMap.id

    nonisolated private static func osmKey(_ index: Int) -> String {
        "\(osm)/14/\(index)/5000@2.0"
    }

    nonisolated private static func retiredKey(_ index: Int) -> String {
        "stadia_outdoors/14/\(index)/5000@2.0"
    }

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

    /// The integrity invariant, unchanged: a trim that takes the very tile a
    /// fetch is in flight for still stops that fetch writing it back.
    ///
    /// The file has to appear *after* the request is on the wire, because the
    /// two conditions are otherwise mutually exclusive — `loadTile` only
    /// reaches the network for a tile that is not on disk, and a trim only
    /// deletes tiles that are. That is the same observation `trimCache`'s own
    /// comment records when it says the safety there "was already arithmetic";
    /// the lock is what makes it an invariant, and this holds it to that.
    @Test("trimming the tile a fetch is in flight for still invalidates it")
    func trimStillInvalidatesTheFetchForTheTileItDeleted() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache

        let fetched = Self.osmKey(0)
        let load = await heldFetch(of: fetched, from: cache)
        try stub.browse(key: fetched)

        let freed = await offMain { cache.trimCache(claimedBy: [], limit: 1) }
        #expect(freed > 0, "the trim has to have taken this tile for the race to exist")
        #expect(!stub.isBrowsed(fetched))

        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image == nil, "a fetch whose tile was deleted must not report success")
        #expect(!stub.isBrowsed(fetched), "and must not put the deleted tile back")
        #expect(!stub.isSaved(fetched))
        #expect(cache.memoryImage(forKey: fetched) == nil)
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

    /// And the same integrity invariant on that path. The tile appears in the
    /// durable tier rather than the browsing one, since that is the only tier
    /// the sweep reaches — one file name, either way, which is what the version
    /// row is keyed by.
    @Test("removing the tile a fetch is in flight for still invalidates it")
    func retiredSweepStillInvalidatesTheFetchForTheTileItDeleted() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        let cache = stub.cache

        let fetched = Self.retiredKey(0)
        let load = await heldFetch(of: fetched, from: cache)
        try stub.save(key: fetched)

        await offMain { cache.removeTilesOfRetiredMaps() }
        #expect(!stub.isSaved(fetched), "the sweep has to have taken this tile for the race to exist")

        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image == nil, "a fetch whose tile was deleted must not report success")
        #expect(!stub.isBrowsed(fetched), "and must not put the deleted tile back")
        #expect(!stub.isSaved(fetched))
    }
}
