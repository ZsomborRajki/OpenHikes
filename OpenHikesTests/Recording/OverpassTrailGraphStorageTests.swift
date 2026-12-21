//
//  OverpassTrailGraphStorageTests.swift
//  OpenHikesTests
//
//  The trail graph's files are a cache: one that cannot be written or read
//  costs a download later, and never the graph a caller has just been given.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Synchronization
import Testing

@Suite("Overpass trail graph: files that cannot be written or read")
struct OverpassTrailGraphStorageTests {
    private static let coordinate = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)

    private static func scratchURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trail-graph-storage-\(UUID().uuidString)")
    }

    private static func provider(in directory: URL, requests: RequestCount) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            transport: { _ in
                requests.add()
                return OverpassHTTPResponse(
                    data: Data(OverpassGraphFixture.alpineRoute.utf8),
                    statusCode: 200,
                    headers: [:]
                )
            }
        )
    }

    /// A file stands where the directory would be made, so nothing can be
    /// written there whatever the process may do.
    @Test("a region whose file cannot be written is still the region that was fetched")
    func unwritableDirectoryKeepsTheFetch() async throws {
        let blocked = Self.scratchURL()
        try Data().write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        let requests = RequestCount()
        let provider = Self.provider(in: blocked, requests: requests)

        let assembled = try await provider.assembledGraph(covering: [Self.coordinate])
        let again = try await provider.assembledGraph(covering: [Self.coordinate])

        #expect(assembled.graph?.edges.count == 1)
        #expect(assembled.failure == nil)
        #expect(assembled.missingRegions.isEmpty)
        #expect(again.graph?.edges.count == 1)
        #expect(requests.value == 1, "the region is kept in memory")
        #expect(try Data(contentsOf: blocked).isEmpty, "precondition: nothing could be written")
    }

    @Test("a region's file that is not JSON is deleted and the region fetched again")
    func undecodableFileIsAMiss() async throws {
        let directory = Self.scratchURL()
        defer { try? FileManager.default.removeItem(at: directory) }
        let requests = RequestCount()
        try await Self.provider(in: directory, requests: requests).prefetch(around: Self.coordinate)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let file = try #require(files.first { $0.pathExtension == OverpassCache.fileExtension })
        try Data("not JSON".utf8).write(to: file)

        let nextLaunch = Self.provider(in: directory, requests: requests)
        #expect(try await nextLaunch.cachedGraph(covering: [Self.coordinate]) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        try Data("not JSON".utf8).write(to: file)
        let assembled = try await nextLaunch.assembledGraph(covering: [Self.coordinate])

        #expect(assembled.graph?.edges.count == 1)
        #expect(assembled.failure == nil)
        #expect(assembled.missingRegions.isEmpty)
        #expect(requests.value == 2)
        let launchAfter = Self.provider(in: directory, requests: requests)
        #expect(await launchAfter.hasCompleteCachedGraph(covering: [Self.coordinate]), "and the file is whole again")
    }
}

/// How many requests a provider's transport was sent.
nonisolated private final class RequestCount: Sendable {
    private let count = Mutex(0)

    var value: Int { count.withLock { $0 } }

    func add() {
        count.withLock { $0 += 1 }
    }
}
