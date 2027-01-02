//
//  TrailGraphEarlierFileTests.swift
//  OpenHikesTests
//
//  What becomes of a region an earlier build filed as JSON: ground the phone
//  has is not asked for again, and a file too large to decode safely goes.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// Overpass, in reach or not, counting what it is asked.
nonisolated private final class CountedOverpass: Sendable {
    private static let successStatusCode = 200

    private let count = Mutex(0)
    private let isReachable: Bool

    init(isReachable: Bool) {
        self.isReachable = isReachable
    }

    var requests: Int { count.withLock(\.self) }

    func respond() throws -> OverpassHTTPResponse {
        count.withLock { $0 += 1 }
        guard isReachable else { throw URLError(.notConnectedToInternet) }
        return OverpassHTTPResponse(
            data: Data(OverpassGraphFixture.alpineRoute.utf8),
            statusCode: Self.successStatusCode,
            headers: [:]
        )
    }
}

@Suite("Trail graph regions an earlier build filed")
struct TrailGraphEarlierFileTests {
    private static let coordinate = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)
    private static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    private let directory = Scratch.path()
    private let clock = TestClock()

    private func provider(_ overpass: CountedOverpass) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(directory: directory, clock: clock.read) { _ in try overpass.respond() }
    }

    /// Leaves the region on disk as an earlier build did, and answers where
    /// and what it holds.
    private func leaveEarlierFile(format: Int? = 2, padding: Int = 0) throws -> (url: URL, graph: TrailGraph) {
        let graph = try OverpassTrailGraphProvider.decodeGraph(from: Data(OverpassGraphFixture.alpineRoute.utf8))
        let region = try #require(provider(CountedOverpass(isReachable: false)).region(containing: Self.coordinate))
        let url = directory.appendingPathComponent("\(region.zoom)-\(region.x)-\(region.y).json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try EarlierTrailGraphFile(fetchedAt: clock.read(), graph: graph, format: format)
            .write(to: url, padding: padding)
        return (url, graph)
    }

    @Test("its region is still current, and no request is made for it")
    func isStillCurrent() async throws {
        let earlier = try leaveEarlierFile()
        let overpass = CountedOverpass(isReachable: true)
        let provider = provider(overpass)

        try await provider.prefetch(around: Self.coordinate)

        #expect(await provider.isKept(around: Self.coordinate))
        #expect(try await provider.cachedGraph(covering: [Self.coordinate]) == earlier.graph)
        #expect(overpass.requests == 0)
    }

    @Test("reading it files it packed, as old as it was")
    func isPackedOnceRead() async throws {
        let earlier = try leaveEarlierFile()
        let fetched = clock.read()
        clock.advance(by: Self.lifetime - 1)

        _ = try await provider(CountedOverpass(isReachable: false)).cachedGraph(covering: [Self.coordinate])

        let file = try Data(contentsOf: earlier.url)
        #expect(CachedTrailGraph.isPacked(file))
        let packed = try CachedTrailGraph(decoding: file)
        #expect(packed.graph == earlier.graph)
        #expect(packed.fetchedAt == fetched)
    }

    @Test("once it has expired, the region fetched again takes its place on disk")
    func isReplacedOnceExpired() async throws {
        let earlier = try leaveEarlierFile()
        clock.advance(by: Self.lifetime + 1)
        let overpass = CountedOverpass(isReachable: true)

        try await provider(overpass).prefetch(around: Self.coordinate)

        #expect(overpass.requests == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files == [earlier.url.lastPathComponent])
        #expect(try Data(contentsOf: earlier.url).starts(with: CachedTrailGraph.magic))
    }

    /// From before the roads were filed with the trails.
    @Test("one of another format is not current, and is still used with no connection")
    func anotherFormatIsUsedOffline() async throws {
        let earlier = try leaveEarlierFile(format: nil)
        let provider = provider(CountedOverpass(isReachable: false))

        await #expect(throws: URLError.self) { try await provider.prefetch(around: Self.coordinate) }

        #expect(await !provider.isKept(around: Self.coordinate))
        #expect(try await provider.cachedGraph(covering: [Self.coordinate]) == earlier.graph)
    }

    /// Decoding a metropolis's takes hundreds of megabytes.
    @Test("one too large to decode is deleted unread, and its region fetched again")
    func tooLargeIsDeleted() async throws {
        let earlier = try leaveEarlierFile(padding: CachedTrailGraph.maximumJSONBytes)
        let overpass = CountedOverpass(isReachable: true)
        let provider = provider(overpass)

        #expect(await !provider.isKept(around: Self.coordinate))
        #expect(!FileManager.default.fileExists(atPath: earlier.url.path))

        try await provider.prefetch(around: Self.coordinate)
        #expect(overpass.requests == 1)
        #expect(await provider.isKept(around: Self.coordinate))
    }
}
