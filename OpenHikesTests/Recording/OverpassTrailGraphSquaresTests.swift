//
//  OverpassTrailGraphSquaresTests.swift
//  OpenHikesTests
//
//  A trail graph provider handed the squares: a region they answer is asked of
//  Overpass not at all, a region they cannot answer is asked as before, and
//  Overpass asking to be left alone stops only what would ask it.
//
//  Asserted on requests, because the point of the squares is the request that
//  is not made.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

/// Answers every Overpass request with what it was given, and counts them.
private actor CountingOverpass {
    private(set) var requests = 0
    private let answer: OverpassHTTPResponse

    init(statusCode: Int = 200, body: String = OverpassGraphFixture.alpineRoute, headers: [String: String] = [:]) {
        answer = OverpassHTTPResponse(data: Data(body.utf8), statusCode: statusCode, headers: headers)
    }

    func respond() -> OverpassHTTPResponse {
        requests += 1
        return answer
    }
}

@Suite("Overpass trail graph with squares")
struct OverpassTrailGraphSquaresTests {
    static let hut = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
    /// The square around ``hut``, holding `OverpassGraphFixture.alpineRoute`'s
    /// walkable way.
    static let square = TrailGraphSquareLibraryTests.found([TrailGraphSquareLibraryTests.localPath])

    private static func makeProvider(
        _ database: StubTrailCellDatabase,
        overpass: CountingOverpass,
        directory: URL,
        clock: TestClock = TestClock()
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: TrailGraphSquareLibrary(database: database, clock: clock.read),
            transport: { _ in await overpass.respond() }
        )
    }

    static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("graph-squares-provider-\(UUID().uuidString)")
    }

    @Test("a region the squares answer asks Overpass nothing")
    func squaresAnswerWithoutOverpass() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase(cells: [TrailGraphSquareLibraryTests.squareName: Self.square])
        let overpass = CountingOverpass()
        let provider = Self.makeProvider(database, overpass: overpass, directory: directory)

        try await provider.prefetch(around: Self.hut)
        let graph = try #require(try await provider.cachedGraph(covering: [Self.hut]))

        #expect(await overpass.requests == 0)
        #expect(graph.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(await provider.hasCompleteCachedGraph(covering: [Self.hut]), "kept as a region like any other")
    }

    @Test("a region the squares do not cover is asked of Overpass as it always was")
    func uncoveredAsksOverpass() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let overpass = CountingOverpass()
        let database = StubTrailCellDatabase(manifest: .absent)
        let provider = Self.makeProvider(database, overpass: overpass, directory: directory)

        try await provider.prefetch(around: Self.hut)
        let graph = try #require(try await provider.cachedGraph(covering: [Self.hut]))

        #expect(await overpass.requests == 1)
        #expect(graph.edges.count == 1, "Overpass's answer, its private way left out as ever")
    }

    /// Overpass's `429` is Overpass's: the squares are asked before it would
    /// be, and a region they cannot answer is still refused without asking.
    /// The square is asked again once the minute it is left alone for has
    /// passed, while Overpass's two minutes have not.
    @Test("Overpass asking to wait stops only the regions that would ask it")
    func aRateLimitStopsOnlyOverpass() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let database = StubTrailCellDatabase(cells: [TrailGraphSquareLibraryTests.squareName: .failed])
        let overpass = CountingOverpass(statusCode: 429, body: "", headers: ["retry-after": "120"])
        let provider = Self.makeProvider(database, overpass: overpass, directory: directory, clock: clock)

        await #expect(throws: TrailGraphProviderError.self) {
            try await provider.prefetch(around: Self.hut)
        }
        await #expect(throws: TrailGraphProviderError.self) {
            try await provider.prefetch(around: Self.hut)
        }
        let refusedWithoutAsking = await overpass.requests
        database.hold(Self.square, as: TrailGraphSquareLibraryTests.squareName)
        clock.advance(by: TrailGraphSquareLibrary.failedRetry + 1)
        try await provider.prefetch(around: Self.hut)

        #expect(refusedWithoutAsking == 1, "the second attempt was refused before Overpass was asked")
        #expect(await overpass.requests == 1)
        #expect(try await provider.cachedGraph(covering: [Self.hut])?.edges.count == 1)
    }

    @Test(
        "a region is kept thirty days from when it was read, off the server or out of a download",
        arguments: [false, true]
    )
    func aRegionExpiresThirtyDaysAfterItWasRead(downloaded: Bool) async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let name = TrailGraphSquareLibraryTests.squareName
        let bytes = TrailGraphSquareFile(ways: [TrailGraphSquareLibraryTests.localPath]).encoded()
        let database = StubTrailCellDatabase(cells: downloaded ? [:] : [name: .found(bytes)])
        let overpass = CountingOverpass()
        let library = TrailGraphSquareLibrary(
            database: database,
            downloads: StubDownloadedSquares(downloaded ? [name: bytes] : [:]),
            clock: clock.read
        )
        func launch() -> OverpassTrailGraphProvider {
            OverpassTrailGraphProvider(
                directory: directory,
                clock: clock.read,
                squares: library,
                transport: { _ in await overpass.respond() }
            )
        }
        let provider = launch()

        try await provider.prefetch(around: Self.hut)
        clock.advance(by: OverpassCache.lifetime - 1)
        let keptOnItsLastDay = await provider.hasCompleteCachedGraph(covering: [Self.hut])
        let readBackOnItsLastDay = await launch().hasCompleteCachedGraph(covering: [Self.hut])
        clock.advance(by: 2)

        #expect(keptOnItsLastDay)
        #expect(readBackOnItsLastDay, "by the next launch, from disk")
        #expect(await !provider.hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(await !launch().hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(database.requests.count == (downloaded ? 0 : 1))
        #expect(await overpass.requests == 0)
    }

    /// The maker's provider and the trails provider are one address to
    /// Overpass, so a `429` either earns stops both.
    @Test("Overpass asking one provider to wait stops the other's requests too")
    func theProvidersShareOverpassRefusal() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let deadline = OverpassRetryDeadline()
        let refusing = CountingOverpass(statusCode: 429, body: "", headers: ["retry-after": "120"])
        let answering = CountingOverpass()
        let routing = OverpassTrailGraphProvider(
            directory: directory.appendingPathComponent("routing"),
            retryDeadline: deadline,
            transport: { _ in await refusing.respond() }
        )
        let trails = OverpassTrailGraphProvider(
            directory: directory.appendingPathComponent("trails"),
            squares: TrailGraphSquareLibrary(
                database: StubTrailCellDatabase(cells: [TrailGraphSquareLibraryTests.squareName: .failed])
            ),
            retryDeadline: deadline,
            transport: { _ in await answering.respond() }
        )

        await #expect(throws: TrailGraphProviderError.self) {
            try await routing.prefetch(around: Self.hut)
        }
        await #expect(throws: TrailGraphProviderError.self) {
            try await trails.prefetch(around: Self.hut)
        }

        #expect(await refusing.requests == 1)
        #expect(await answering.requests == 0, "refused before Overpass was asked")
    }

    /// `Retry-After` counts from the answer, and a request can be on the wire
    /// for most of a minute.
    @Test("a wait Overpass asks for runs from its answer, not from the request", arguments: [false, true])
    func theWaitRunsFromTheAnswer(withSquares: Bool) async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let deadline = OverpassRetryDeadline()
        let overpass = CountingOverpass(statusCode: 429, body: "", headers: ["retry-after": "120"])
        let failing = StubTrailCellDatabase(cells: [TrailGraphSquareLibraryTests.squareName: .failed])
        let provider = OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: withSquares ? TrailGraphSquareLibrary(database: failing, clock: clock.read) : nil,
            retryDeadline: deadline,
            transport: { _ in
                clock.advance(by: 20)
                return await overpass.respond()
            }
        )

        await #expect(throws: TrailGraphProviderError.rateLimited(retryAfter: 120)) {
            try await provider.prefetch(around: Self.hut)
        }

        #expect(deadline.delay(at: clock.now) == 120)
    }

    /// A region the squares cannot answer, while the shared deadline holds,
    /// is refused before Overpass is asked. That refusal is the deadline's
    /// own, read back, and must not be recorded again: at a later clock
    /// reading it would push back the wait every search shares, though
    /// nothing more reached Overpass.
    @Test("a refusal before Overpass is asked leaves the shared deadline where it was")
    func localRefusalKeepsTheDeadline() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let refusedAt = clock.now
        let deadline = OverpassRetryDeadline()
        deadline.refuse(for: 30, at: refusedAt)
        let overpass = CountingOverpass()
        let provider = OverpassTrailGraphProvider(
            directory: directory,
            // Every reading a second later than the last, so a refusal
            // recorded again lands later than the one it read.
            clock: {
                clock.advance(by: 1)
                return clock.now
            },
            squares: TrailGraphSquareLibrary(
                database: StubTrailCellDatabase(cells: [TrailGraphSquareLibraryTests.squareName: .failed])
            ),
            retryDeadline: deadline,
            transport: { _ in await overpass.respond() }
        )

        await #expect(throws: TrailGraphProviderError.self) {
            try await provider.prefetch(around: Self.hut)
        }

        #expect(await overpass.requests == 0)
        #expect(deadline.delay(at: refusedAt.addingTimeInterval(30)) == nil, "the deadline Overpass set still holds")
    }

    @Test("the regions' directory is left out of the device's backups")
    func regionsAreNotBackedUp() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = StubTrailCellDatabase(cells: [TrailGraphSquareLibraryTests.squareName: Self.square])
        let provider = Self.makeProvider(database, overpass: CountingOverpass(), directory: directory)

        try await provider.prefetch(around: Self.hut)

        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
}
