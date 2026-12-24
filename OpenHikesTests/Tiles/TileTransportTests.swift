//
//  TileTransportTests.swift
//  OpenHikesTests
//
//  `TileCache` from "the renderer wants this tile" to "here is an image", with
//  the tile server replaced by a script the test writes (`StubTileProtocol`).
//  Serialized because that script is process-wide.
//

import Foundation
import MapKit
@testable import OpenHikes
import Synchronization
import Testing

@Suite("Tile transport", .serialized)
struct TileTransportTests {
    let key = "osm/14/2638/6357@2.0"

    func url(_ suffix: String = "14/2638/6357.png") -> URL {
        guard let url = URL(string: "https://tiles.example.invalid/\(suffix)") else {
            preconditionFailure("Invalid test URL suffix: \(suffix)")
        }
        return url
    }

    // MARK: What comes back off the wire

    @Test("a tile that loads is returned and cached in the browsing tier")
    func successfulFetchIsCachedEphemerally() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())

        let image = await stub.cache.loadTile(forKey: key, url: url())

        #expect(image != nil)
        #expect(StubTileProtocol.requestCount == 1)
        #expect(stub.isBrowsed(key), "a tile fetched to draw the map is the OS's to reclaim")
        #expect(!stub.isSaved(key), "and is not offline coverage")
        #expect(stub.cache.memoryImage(forKey: key) != nil, "and is in memory for the next draw pass")
    }

    @Test("a server error yields no tile and caches nothing", arguments: [404, 429, 500, 503])
    func serverErrorsAreRefused(status: Int) async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .status(status))

        let image = await stub.cache.loadTile(forKey: key, url: url())

        #expect(image == nil, "HTTP \(status) is not a tile")
        #expect(!stub.isBrowsed(key), "and an error body must never be written as one")
        #expect(!stub.isSaved(key))
        #expect(stub.cache.memoryImage(forKey: key) == nil)
    }

    /// Such as a captive portal's login page, an HTML rate-limit notice or a
    /// truncated download. Cached, it would fill the key with a file that never
    /// decodes.
    @Test("a 200 that isn't an image is refused")
    func undecodableBodyIsRefused() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .undecodable())

        let image = await stub.cache.loadTile(forKey: key, url: url())

        #expect(image == nil)
        #expect(!stub.isBrowsed(key))
        #expect(stub.cache.memoryImage(forKey: key) == nil)
    }

    @Test("a response that isn't HTTP is refused")
    func nonHTTPResponseIsRefused() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: Response.nonHTTPTile)

        #expect(await stub.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(!stub.isBrowsed(key))
    }

    @Test("a transport failure is a miss")
    func transportFailureIsAMiss() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: Response(failure: URLError(.timedOut)))

        #expect(await stub.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(!stub.isBrowsed(key))
    }

    /// Sending the default User-Agent is grounds for being blocked. Read off the
    /// request URLSession made, not off the string the configuration was handed.
    @Test("every tile request identifies the app, as OSM's policy requires")
    func requestsCarryTheIdentifyingUserAgent() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())

        await stub.cache.loadTile(forKey: key, url: url())

        #expect(StubTileProtocol.requests.count == 1, "precondition: the load reached the network")
        for request in StubTileProtocol.requests {
            #expect(request.value(forHTTPHeaderField: "User-Agent") == TileCache.userAgent)
        }
    }

    // MARK: Which tier answers

    @Test("a tile in memory is served without touching the network")
    func memoryHitMakesNoRequest() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())

        await stub.cache.loadTile(forKey: key, url: url())
        #expect(StubTileProtocol.requestCount == 1)

        await stub.cache.loadTile(forKey: key, url: url())
        #expect(StubTileProtocol.requestCount == 1, "the second draw pass must not re-request it")
    }

    @Test("a tile on disk is served without a request", arguments: [false, true])
    func diskHitMakesNoRequest(durable: Bool) async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        // Nothing scripted: any request at all fails the test loudly.
        try stub.place(in: durable ? stub.savedFile(for: key) : stub.browsedFile(for: key))

        let image = await stub.cache.loadTile(forKey: key, url: url())

        #expect(image != nil, "the tile is on disk; offline is exactly when this matters")
        #expect(StubTileProtocol.requestCount == 0)
    }

    /// Seven days is what OpenStreetMap's tile usage policy asks for.
    @Test("an expired tile is refetched rather than served")
    func expiredTileIsRefetched() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        try stub.place(in: stub.browsedFile(for: key), agedByDays: 8)
        StubTileProtocol.alwaysRespond(with: .tile())

        let image = await stub.cache.loadTile(forKey: key, url: url())

        #expect(image != nil)
        #expect(StubTileProtocol.requestCount == 1, "past its TTL, the cached copy is not an answer")
        #expect(stub.isBrowsed(key), "and the fresh one takes its place")
    }

    @Test("a tile inside its TTL is still served from disk")
    func freshTileIsNotRefetched() async throws {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        try stub.place(in: stub.browsedFile(for: key), agedByDays: 6)

        #expect(await stub.cache.loadTile(forKey: key, url: url()) != nil)
        #expect(StubTileProtocol.requestCount == 0)
    }

    // MARK: Offline and reconnect

    /// Otherwise every visible tile fires a doomed load on every draw pass.
    @Test("offline, an uncached tile fails without a request")
    func offlineShortCircuits() async {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }

        #expect(await stub.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(StubTileProtocol.requestCount == 0)
    }

    @Test("offline, a saved tile is still served")
    func offlineStillServesSavedTiles() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        try stub.place(in: stub.savedFile(for: key))

        #expect(await stub.cache.loadTile(forKey: key, url: url()) != nil)
        #expect(StubTileProtocol.requestCount == 0)
    }

    // MARK: Energy and metering

    /// The notification is what clears the renderers' failure logs and redraws.
    @Test("reconnecting notifies renderers so they can retry")
    func reconnectNotifiesObservers() async {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }

        final class Listener: TileCacheObserver, @unchecked Sendable {
            var reconnects = 0

            func tileCacheDidUnblockInteractiveFetches() { reconnects += 1 }
        }

        let listener = Listener()
        stub.cache.addObserver(listener)

        stub.cache.setReachable(true)
        // The notification hops to the main queue before it reaches a renderer.
        await settleDelegateHop(until: "the reconnect to reach the renderer") {
            listener.reconnects == 1
        }
        #expect(listener.reconnects == 1)

        // Only the offline-to-online edge counts. A second notification would
        // have been on the main queue ahead of the probe that follows, and that
        // queue is serial, so a probe that has run proves there was none.
        stub.cache.setReachable(true)
        await mainQueueRoundTrip()
        #expect(listener.reconnects == 1)
    }

    /// One trip through the main *dispatch* queue, where
    /// `TileCache.notifyInteractiveFetchUnblocked()` posts its work. The queue
    /// is serial, so this runs after anything posted before it.
    private func mainQueueRoundTrip() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    @Test("reconnecting lets requests through again")
    func reconnectResumesRequests() async {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())

        #expect(await stub.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(StubTileProtocol.requestCount == 0)

        stub.cache.setReachable(true)
        #expect(await stub.cache.loadTile(forKey: key, url: url()) != nil)
        #expect(StubTileProtocol.requestCount == 1)
    }

    // MARK: Deduplication

    /// The tile for `first`, whose answer is held until `caller` is waiting for
    /// the same tile, and `caller`'s own for `second`.
    private func overlappingLoads(
        from cache: TileCache,
        first: URL,
        second: URL,
        by caller: SecondCaller
    ) async -> (first: TileImage?, second: TileImage?) {
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()
        let firstLoad = Task { await cache.loadTile(forKey: key, url: first) }
        await settleDelegateHop(until: "the first caller's request to go out") { StubTileProtocol.requestCount == 1 }
        let secondLoad = Task(executorPreference: caller.queue) { await cache.loadTile(forKey: key, url: second) }
        await settleDelegateHop(until: "the second caller to wait for the tile") { caller.isWaiting }
        StubTileProtocol.releaseResponses()
        return await (firstLoad.value, secondLoad.value)
    }

    @Test("two callers don't ask for the same tile twice")
    func concurrentFetchesAreDeduplicated() async {
        let card = SecondCaller()
        let stub = TileSandbox(scripted: true, power: card.readPower())
        defer { stub.tearDown() }

        let images = await overlappingLoads(from: stub.cache, first: url(), second: url(), by: card)

        #expect(images.first != nil, "the map gets its tile")
        #expect(images.second != nil, "and so does the card")
        #expect(StubTileProtocol.requestCount == 1, "one tile, one request")
    }

    /// A leaked in-flight entry would answer every later request from a task
    /// that has already completed, and pin a failed tile for good.
    @Test("a key is fetchable again once its in-flight fetch is done")
    func inFlightEntriesAreReleased() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        // The first attempt fails, so nothing is cached to answer the second.
        StubTileProtocol.alwaysRespond(with: .status(500))
        #expect(await stub.cache.loadTile(forKey: key, url: url()) == nil)
        #expect(StubTileProtocol.requestCount == 1)

        StubTileProtocol.alwaysRespond(with: .tile())
        #expect(
            await stub.cache.loadTile(forKey: key, url: url()) != nil,
            "a retry after a failure must reach the network, not a spent task"
        )
        #expect(StubTileProtocol.requestCount == 2)
    }

    @Test("removing a key invalidates its in-flight fetch")
    func removalWinsAgainstInFlightFetch() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        StubTileProtocol.holdResponses()

        let cache = stub.cache
        let load = Task {
            await cache.loadTile(forKey: key, url: url())
        }
        await StubTileProtocol.waitForRequest()

        await offMain {
            cache.removeTiles(forKeys: [key])
        }
        StubTileProtocol.releaseResponses()
        let image = await load.value

        #expect(image == nil)
        #expect(!stub.isBrowsed(key))
        #expect(!stub.isSaved(key))
        #expect(cache.memoryImage(forKey: key) == nil)
    }

    @Test("same-key callers share the first in-flight URL")
    func sameKeyDifferentURLUsesFirstRequest() async {
        let caller = SecondCaller()
        let stub = TileSandbox(scripted: true, power: caller.readPower())
        defer { stub.tearDown() }
        let firstURL = url("first.png")

        let images = await overlappingLoads(from: stub.cache, first: firstURL, second: url("second.png"), by: caller)

        #expect(images.first != nil)
        #expect(images.second != nil)
        #expect(StubTileProtocol.requestCount == 1)
        #expect(StubTileProtocol.requests.first?.url == firstURL)
    }

    // MARK: The overlay's contract with the renderer

    /// `CachingTileOverlayRenderer` decides whether to schedule a retry purely
    /// from what `cacheTile` returns.
    @Test("the overlay reports a loaded tile to the renderer")
    func overlayReportsSuccess() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())

        let overlay = TileOverlay(
            providerID: "osm",
            urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
            cache: stub.cache,
            autoSaveStore: stub.store
        )
        let path = MKTileOverlayPath(x: 9500, y: 14_600, z: 15, contentScaleFactor: 2)

        let disposition = await offMain { await overlay.cacheTile(at: path) }
        #expect(disposition == .loaded, "a loaded tile clears the renderer's backoff for that key")
        #expect(StubTileProtocol.requestCount == 1)
    }

    @Test("the overlay reports a failed tile to the renderer")
    func overlayReportsFailure() async {
        let stub = TileSandbox(scripted: true)
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .status(500))

        let overlay = TileOverlay(
            providerID: "osm",
            urlTemplate: "https://tiles.example.invalid/{z}/{x}/{y}.png",
            cache: stub.cache,
            autoSaveStore: stub.store
        )
        let path = MKTileOverlayPath(x: 9500, y: 14_600, z: 15, contentScaleFactor: 2)

        let disposition = await offMain { await overlay.cacheTile(at: path) }
        #expect(disposition == .failed, "a 500 makes the renderer record a failure and schedule a retry")
    }
}

private typealias Response = StubTileProtocol.Response

private extension StubTileProtocol.Response {
    /// A 200 delivered with a plain `URLResponse` — no status code to read.
    static var nonHTTPTile: Self {
        Self(data: TileStore.tileData, isHTTP: false)
    }
}

/// A caller that loads a tile on ``queue``, and says when it waits for one. That
/// it shares a request shows nowhere else while the request is out.
///
/// The cache reads the power state once memory and disk have had no answer, and
/// waits for nothing between that and the tile's request. So a block enqueued
/// behind that read runs when the caller has come to its wait, and a tile that
/// lands from then on is one it can get only from a request.
nonisolated private final class SecondCaller: Sendable {
    private static let isCurrent = DispatchSpecificKey<Bool>()

    let queue = DispatchQueue(label: "TileTransportTests.second-caller")
    private let waits = Mutex(false)

    var isWaiting: Bool { waits.withLock { $0 } }

    init() {
        queue.setSpecific(key: Self.isCurrent, value: true)
    }

    /// The cache's power state, for every caller.
    func readPower() -> PowerState {
        if DispatchQueue.getSpecific(key: Self.isCurrent) == true {
            queue.async { self.waits.withLock { $0 = true } }
        }
        return PowerState()
    }
}

/// `offMain` in `TestSupport` for an async body, which `cacheTile` needs.
@concurrent
private func offMain<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
    await work()
}
