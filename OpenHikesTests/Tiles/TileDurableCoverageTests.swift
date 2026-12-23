//
//  TileDurableCoverageTests.swift
//  OpenHikesTests
//
//  Age decides when to refresh saved coverage, never when to drop it: the saved
//  copy is drawn while a refresh is refused or fails, and only bytes that have
//  arrived replace it.
//
//  `.serialized` because `StubTileProtocol`'s script is process-wide.
//

import Foundation
@testable import OpenHikes
import RealModule
import Testing

@Suite("Durable tile coverage", .serialized)
struct TileDurableCoverageTests {
    private static let staleByDays: Double = 8

    private static func key(_ index: Int) -> String {
        "osm/15/\(9500 + index)/14600@2.0"
    }

    private static func url(_ index: Int) -> URL {
        guard let url = URL(string: "https://tiles.example.invalid/15/\(9500 + index)/14600.png") else {
            preconditionFailure("Invalid test URL for tile \(index)")
        }
        return url
    }

    /// A refreshed tile has the name and very nearly the size of the one it
    /// replaced, so the date is what tells them apart.
    private static func modificationDate(of file: URL) throws -> Date {
        try #require(
            try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        )
    }

    /// To the second rather than `==`: the date is written through one API and
    /// read back through another, and can differ in its last bits.
    private static func isDated(_ file: URL, like date: Date) throws -> Bool {
        try modificationDate(of: file).timeIntervalSince(date).isApproximatelyEqual(to: 0, absoluteTolerance: 1)
    }

    /// Saved coverage a day past its TTL. The caller scripts the transport.
    private static func sandboxWithStaleCoverage(
        _ index: Int = 0,
        reachable: Bool = true
    ) throws -> TileSandbox {
        let stub = TileSandbox(reachable: reachable, scripted: true)
        try stub.place(in: stub.savedFile(for: key(index)), agedByDays: staleByDays)
        return stub
    }

    // MARK: - Offline, which is what the coverage was saved for

    @Test("stale saved coverage is drawn offline, and survives being drawn")
    func staleCoverageIsServedOffline() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)
        let file = stub.savedFile(for: key)
        let before = try Self.modificationDate(of: file)

        let image = await stub.cache.loadTile(forKey: key, url: Self.url(0))

        #expect(image != nil, "a week-old map of the same valley is still a map of that valley")
        #expect(stub.isSaved(key), "and the bytes the hike claims are still on disk")
        #expect(try Self.modificationDate(of: file) == before, "nothing rewrote them")
        #expect(StubTileProtocol.requestCount == 0, "offline, so no request was even attempted")
    }

    @Test("stale saved coverage can be drawn again and again")
    func staleCoverageSurvivesRepeatedDraws() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)

        for pass in 1...3 {
            let image = await stub.cache.loadTile(forKey: key, url: Self.url(0))
            #expect(image != nil, "draw \(pass) found the saved tile")
        }
        #expect(stub.isSaved(key))
    }

    /// `draw` paints from the memory tier alone, so a tile that loads and is
    /// not there is a draw/load loop with nothing on screen.
    @Test("served coverage reaches the memory tier the map draws from")
    func staleCoverageIsDrawable() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)

        #expect(await stub.cache.loadTile(forKey: key, url: Self.url(0)) != nil)

        #expect(
            stub.cache.memoryImage(forKey: key) != nil,
            "the draw pass that asked for this tile has to be able to paint it"
        )
    }

    /// By a reference date, because a memory entry's age is when it was cached,
    /// which nothing on disk can backdate.
    @Test("a served stale entry is dropped again so the refresh is retried")
    func staleMemoryEntryExpiresForRecheck() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)
        #expect(await stub.cache.loadTile(forKey: key, url: Self.url(0)) != nil)

        let pastRecheck = Date(timeIntervalSinceNow: TileCache.staleCoverageRecheckInterval + 60)

        #expect(stub.cache.memoryImage(forKey: key, referenceDate: pastRecheck) == nil)
        #expect(
            stub.cache.memoryImage(forKey: key) == nil,
            "and the lookup evicts it, rather than only declining to return it"
        )
        #expect(stub.isSaved(key), "the saved bytes are untouched by any of that")
    }

    // MARK: - Online, where the point is to refresh rather than to serve stale

    @Test("a successful refresh replaces the saved bytes in place")
    func successfulRefreshReplacesSavedBytes() async throws {
        let stub = try Self.sandboxWithStaleCoverage()
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .tile())
        let key = Self.key(0)
        let file = stub.savedFile(for: key)
        let placed = try Self.modificationDate(of: file)

        let image = await stub.cache.loadTile(forKey: key, url: Self.url(0))

        #expect(image != nil)
        #expect(StubTileProtocol.requestCount == 1, "stale coverage is refreshed, not simply served")
        #expect(stub.isSaved(key), "and the replacement stays durable")
        #expect(!stub.isBrowsed(key), "a refreshed durable tile must not reappear as reclaimable cache")
        #expect(try Self.modificationDate(of: file) > placed, "the bytes were replaced")
    }

    @Test("a failed refresh leaves the saved bytes intact and still draws them")
    func failedRefreshKeepsSavedBytes() async throws {
        let stub = try Self.sandboxWithStaleCoverage()
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .status(500))
        let key = Self.key(0)
        let file = stub.savedFile(for: key)
        let placed = try Self.modificationDate(of: file)

        let image = await stub.cache.loadTile(forKey: key, url: Self.url(0))

        #expect(StubTileProtocol.requestCount == 1, "precondition: the refresh was attempted")
        #expect(image != nil, "the hiker keeps the map they saved")
        #expect(stub.isSaved(key))
        #expect(try Self.modificationDate(of: file) == placed, "a failed refresh writes nothing")
    }

    /// A captive portal's login page arrives as a 200.
    @Test("an undecodable response does not overwrite saved coverage")
    func undecodableRefreshKeepsSavedBytes() async throws {
        let stub = try Self.sandboxWithStaleCoverage()
        defer { stub.tearDown() }
        StubTileProtocol.alwaysRespond(with: .undecodable())
        let key = Self.key(0)
        let file = stub.savedFile(for: key)
        let placed = try Self.modificationDate(of: file)

        let image = await stub.cache.loadTile(forKey: key, url: Self.url(0))

        #expect(image != nil, "the saved tile is the usable one here, not the response")
        #expect(try Self.modificationDate(of: file) == placed)
    }

    // MARK: - What serving stale coverage must not cost

    /// Drawing the saved copy reports `.loaded`, which clears the renderer's
    /// failure log, so the server's deadline has to be checked before the
    /// request is made.
    @Test("a standing Retry-After is honoured even while stale coverage is drawn")
    func retryAfterOutlivesTheStaleRecheck() async throws {
        let stub = try Self.sandboxWithStaleCoverage()
        defer { stub.tearDown() }
        let key = Self.key(0)
        StubTileProtocol.alwaysRespond(
            with: .init(
                statusCode: RetryAfterHeader.tooManyRequests,
                data: Data("slow down".utf8),
                headers: [RetryAfterHeader.name: "900"]
            )
        )

        #expect(await stub.cache.loadTile(forKey: key, url: Self.url(0)) != nil)
        #expect(StubTileProtocol.requestCount == 1, "precondition: the refresh was attempted once")
        #expect(stub.cache.retryDeadline(for: Self.url(0)) != nil, "precondition: the server named a deadline")

        // As on a redraw past the recheck window, when the memory entry is gone.
        stub.cache.memory.removeAllObjects()
        let image = await stub.cache.loadTile(forKey: key, url: Self.url(0))

        #expect(StubTileProtocol.requestCount == 1, "the server said fifteen minutes and meant it")
        #expect(image != nil, "and the hiker still gets the map they saved while it waits")
    }

    /// The renderer answers the unblock notification with a redraw, which reads
    /// the memory tier first, so coverage admitted offline has to stop
    /// answering there.
    @Test("stale coverage stops answering from memory once fetching is unblocked")
    func reconnectRetiresServedStaleCoverage() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)
        #expect(await stub.cache.loadTile(forKey: key, url: Self.url(0)) != nil)
        #expect(stub.cache.memoryImage(forKey: key) != nil, "precondition: it was drawn")

        stub.cache.setReachable(true)

        #expect(
            stub.cache.memoryImage(forKey: key) == nil,
            "the next draw has to go back down to the load path, not repaint the offline answer"
        )
        #expect(stub.isSaved(key), "retiring the memory entry does not touch the saved bytes")
    }

    /// An older build could leave the same key in both tiers.
    @Test("a browsing copy newer than its durable twin is promoted, not discarded")
    func promoteKeepsTheNewerDuplicate() async throws {
        let stub = try Self.sandboxWithStaleCoverage()
        defer { stub.tearDown() }
        let key = Self.key(0)
        let browsed = stub.browsedFile(for: key)
        try stub.place(in: browsed, agedByDays: 1)
        let browsedAt = try Self.modificationDate(of: browsed)

        let cache = stub.cache
        let saved = await offMain { cache.promoteCachedTile(forKey: key) }

        #expect(saved, "the key is durable either way")
        #expect(!stub.isBrowsed(key), "and only one file is left behind")
        #expect(
            try Self.isDated(stub.savedFile(for: key), like: browsedAt),
            "the day-old bytes are the ones kept, dated as they were fetched"
        )
    }

    @Test("the launch sweep keeps the newer duplicate too")
    func launchSweepKeepsTheNewerDuplicate() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)
        let browsed = stub.browsedFile(for: key)
        try stub.place(in: browsed, agedByDays: 1)
        let browsedAt = try Self.modificationDate(of: browsed)
        let cache = stub.cache

        let removed = await offMain { cache.removeExpiredTiles() }

        #expect(removed == 1, "the browsing tier is one file lighter either way")
        #expect(stub.isSaved(key))
        #expect(!stub.isBrowsed(key))
        #expect(try Self.isDated(stub.savedFile(for: key), like: browsedAt))
    }

    @Test("an older browsing duplicate is still discarded")
    func promoteDiscardsTheOlderDuplicate() async throws {
        let stub = try Self.sandboxWithStaleCoverage()
        defer { stub.tearDown() }
        let key = Self.key(0)
        try stub.place(in: stub.browsedFile(for: key), agedByDays: Self.staleByDays + 1)
        let savedAt = try Self.modificationDate(of: stub.savedFile(for: key))
        let cache = stub.cache

        #expect(await offMain { cache.promoteCachedTile(forKey: key) })

        #expect(!stub.isBrowsed(key))
        #expect(try Self.modificationDate(of: stub.savedFile(for: key)) == savedAt, "nothing rewrote the saved copy")
    }

    /// A load can meet the duplicates before the launch sweep does, and asking
    /// the browsing tier for an expired file unlinks it.
    @Test("a load past the TTL keeps the newer of two stale duplicates")
    func loadKeepsTheNewerStaleDuplicate() async throws {
        let stub = TileSandbox(reachable: false, scripted: true)
        defer { stub.tearDown() }
        let key = Self.key(0)
        try stub.place(in: stub.savedFile(for: key), agedByDays: Self.staleByDays * 4)
        let browsed = stub.browsedFile(for: key)
        try stub.place(in: browsed, agedByDays: Self.staleByDays)
        let browsedAt = try Self.modificationDate(of: browsed)
        let cache = stub.cache

        #expect(await cache.loadTile(forKey: key, url: Self.url(0)) != nil, "offline, saved coverage is still drawn")

        #expect(!stub.isBrowsed(key), "one file per key either way")
        #expect(stub.isSaved(key), "and it is the durable one")
        #expect(
            try Self.isDated(stub.savedFile(for: key), like: browsedAt),
            "the month-old bytes are not what a device holding week-old ones should be drawn"
        )
    }

    // MARK: - What the hike's manifest is allowed to promise

    @Test("saved coverage still measures after the launch sweep has run")
    func claimedBytesSurviveTheLaunchSweep() async throws {
        let stub = try Self.sandboxWithStaleCoverage(reachable: false)
        defer { stub.tearDown() }
        let key = Self.key(0)
        let cache = stub.cache

        let removed = await offMain { cache.removeExpiredTiles() }
        #expect(removed == 0, "there is nothing in the browsing tier, and coverage is not swept")

        let measured = try await offMain { try cache.bytes(forKeys: [key]) }
        #expect(measured == TileStore.tileByteCount, "the hike's row still describes bytes that exist")
    }

    @Test("a promote that finds stale durable coverage reports it as saved")
    func promoteTreatsStaleCoverageAsSaved() async throws {
        let sandbox = TileSandbox()
        let stale = Self.key(0)
        try sandbox.place(in: sandbox.savedFile(for: stale), agedByDays: Self.staleByDays)

        // Nothing in the browsing tier, so the durable tier alone answers.
        #expect(await offMain { sandbox.cache.promoteCachedTile(forKey: stale) })
        #expect(sandbox.isSaved(stale))
    }
}
