//
//  OverpassTrailGraphReadTests.swift
//  OpenHikesTests
//
//  Which copy of a region a trail graph provider's cached read answers with,
//  and that a long route's regions come out as one graph.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

/// Overpass answering from a script, one answer a request, with the last one
/// held until the test releases it.
private actor HeldLastOverpass {
    private var answers: [OverpassHTTPResponse]
    private let gate = AsyncGate()

    init(_ answers: [OverpassHTTPResponse]) {
        self.answers = answers
    }

    func respond() async -> OverpassHTTPResponse {
        let answer = answers.removeFirst()
        if answers.isEmpty { await gate.wait() }
        return answer
    }

    func release() async {
        await gate.open()
    }
}

/// Whether the read has returned.
@MainActor
private final class Flag {
    var isRaised = false
}

@Suite("Overpass trail graph: reading a route's regions")
struct OverpassTrailGraphReadTests {
    private static let hut = OverpassTrailGraphDownloadsTests.hut
    private static let pastLifetime = OverpassCache.lifetime + 1
    private static let serverError = 500
    private static let onePath = answer(OverpassGraphFixture.alpineRoute)
    private static let noPaths = answer(#"{"elements":[]}"#)
    private static let failure = answer("", statusCode: serverError)

    private static func answer(_ body: String, statusCode: Int = 200) -> OverpassHTTPResponse {
        OverpassHTTPResponse(data: Data(body.utf8), statusCode: statusCode, headers: [:])
    }

    private static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trail-graph-read-\(UUID().uuidString)")
    }

    /// Reads the hut's region while the last of `answers` is on its way, the
    /// ones before it having been fetched and expired. The answer is let go
    /// once the read has joined it.
    ///
    /// - Parameter rewinding: Whether the clock is put back once the last
    ///   request is out, which makes the kept copy current again. The answer
    ///   is then let go once the read has returned without it.
    private func read(
        whileFetchingLastOf answers: [OverpassHTTPResponse],
        rewinding: Bool = false
    ) async throws -> TrailGraph? {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let overpass = HeldLastOverpass(answers)
        let provider = OverpassTrailGraphProvider(directory: directory, clock: clock.read) { _ in
            await overpass.respond()
        }
        let region = try #require(provider.region(containing: Self.hut))
        for _ in answers.dropLast() {
            try await provider.prefetch(around: Self.hut)
            clock.advance(by: Self.pastLifetime)
        }

        let fetching = Task { try await provider.prefetch(around: Self.hut) }
        await settleDelegateHop(until: "the last request to be under way") {
            await provider.waiterCount(for: region) == 1
        }
        if rewinding { clock.advance(by: -Self.pastLifetime) }
        let returned = Flag()
        let reading = Task {
            defer { returned.isRaised = true }
            return try await provider.cachedGraph(covering: [Self.hut])
        }
        if rewinding {
            await settleDelegateHop(until: "the read to return without the request") { returned.isRaised }
        } else {
            await settleDelegateHop(until: "the read to join the request") {
                await provider.waiterCount(for: region) == 2
            }
        }
        await overpass.release()
        _ = await fetching.result
        return try await reading.value
    }

    @Test("a current copy is read rather than the one on its way", .timeLimit(.minutes(1)))
    func currentBeforeInFlight() async throws {
        let graph = try await read(whileFetchingLastOf: [Self.onePath, Self.noPaths], rewinding: true)
        #expect(graph?.edges.count == 1)
    }

    @Test("the copy on its way is read rather than an expired one", .timeLimit(.minutes(1)))
    func inFlightBeforeExpired() async throws {
        let graph = try await read(whileFetchingLastOf: [Self.onePath, Self.noPaths])
        #expect(graph?.edges.isEmpty == true)
    }

    @Test("an expired copy is read where the one on its way fails", .timeLimit(.minutes(1)))
    func expiredWhereTheFetchFails() async throws {
        let graph = try await read(whileFetchingLastOf: [Self.onePath, Self.failure])
        #expect(graph?.edges.count == 1)
    }

    @Test("a fetch that fails over no copy at all is the read's failure", .timeLimit(.minutes(1)))
    func failureWithNoCopy() async {
        await #expect(throws: TrailGraphProviderError.server(statusCode: Self.serverError)) {
            try await read(whileFetchingLastOf: [Self.failure])
        }
    }

    /// Every region downloaded, half of them past the network's budget, with
    /// a path of its own and one from its middle to the next region's, so that
    /// neighbors hold the same edge and nodes.
    @Test("a long route's graph is its regions merged one after another")
    func longRouteIsItsRegionsInTurn() async throws {
        typealias Downloads = OverpassTrailGraphDownloadsTests
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let regions = (0..<OverpassTrailGraphProvider.maximumPrefetchRegions * 2).map { step in
            TrailGraphRegion(zoom: 12, x: Downloads.region.x + step, y: Downloads.region.y)
        }
        let middles = regions.map(Downloads.middle(of:))
        let nodes = middles.enumerated().map { index, middle in
            TrailGraphSquareLibraryTests.node(Int64(index), middle.latitude, middle.longitude)
        }
        let ways = zip(nodes, nodes.dropFirst()).map { from, to in
            TrailGraphSquareFile.Way(id: from.id, highway: "path", tags: [:], nodes: [from, to])
        }
        let ownWays = middles.enumerated().map { index, middle in
            let id = Int64(regions.count + index)
            let end = TrailGraphSquareLibraryTests.node(id, middle.latitude + 0.001, middle.longitude)
            return TrailGraphSquareFile.Way(id: id, highway: "path", tags: [:], nodes: [nodes[index], end])
        }
        let held = regions.enumerated().map { index, region in
            let touching = ways[max(index - 1, 0)..<min(index + 1, ways.count)] + [ownWays[index]]
            return (Downloads.name(of: region), TrailGraphSquareFile(ways: Array(touching)).encoded())
        }
        let database = StubTrailCellDatabase()
        database.fail(with: URLError(.notConnectedToInternet))
        let provider = OverpassTrailGraphProvider(
            directory: directory,
            squares: TrailGraphSquareLibrary(
                server: database,
                downloads: StubDownloadedSquares(Dictionary(uniqueKeysWithValues: held))
            ),
            transport: { _ in throw URLError(.notConnectedToInternet) }
        )
        var inTurn = TrailGraph.empty
        for middle in middles {
            inTurn = inTurn.merging(try #require(await provider.downloadedGraph(around: middle)))
        }

        let assembled = try await provider.assembledGraph(covering: middles)

        #expect(assembled.failure == nil)
        #expect(assembled.missingRegions.isEmpty)
        #expect(assembled.graph == inTurn)
        #expect(assembled.graph?.nodes.map(\.id) == Array(0..<Int64(regions.count * 2)), "each node once, in order")
        #expect(assembled.graph?.edges.map(\.id.wayID) == (ways + ownWays).map(\.id), "each edge once, in order")
    }
}
