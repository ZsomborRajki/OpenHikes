//
//  OverpassTrailGraphArrivalTests.swift
//  OpenHikesTests
//
//  A trail graph provider dates each region it keeps by the download that
//  held it as it was asked for, never by when its answer landed
//  (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``). The claims
//  held here:
//
//  - **A question asked once an area opened is not joined to a request sent
//    before it**, and that request, landing after the area's own read, does
//    not take the area's place.
//  - **A file a build before this one wrote**, which says nothing of a
//    download, is read again out of a download that holds its region once,
//    and then kept, across launches.
//
//  Asserted on requests and on reads of the downloads, as
//  ``OverpassTrailGraphDownloadsTests`` is, and never the network — see
//  *Deliberate test seams*.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Overpass trail graph: a region dated by its download")
struct OverpassTrailGraphArrivalTests {
    private static let hut = OverpassTrailGraphDownloadsTests.hut
    private static let name = OverpassTrailGraphDownloadsTests.name

    private static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trail-graph-arrival-\(UUID().uuidString)")
    }

    private static func provider(
        in directory: URL,
        server: any TrailCellFetching,
        downloads: StubDownloadedSquares,
        clock: TestClock
    ) -> OverpassTrailGraphProvider {
        OverpassTrailGraphProvider(
            directory: directory,
            clock: clock.read,
            squares: TrailGraphSquareLibrary(database: server, downloads: downloads, clock: clock.read),
            transport: { _ in throw URLError(.notConnectedToInternet) }
        )
    }

    /// A request for the region is out to the server, which has nothing
    /// there, when an area holding a path there opens. A question asked then
    /// reads the area rather than joining it, and the server's empty answer,
    /// landing afterwards, leaves the area's copy the one kept.
    @Test(
        "a request sent before an area opened is not joined, and its answer does not take the area's place",
        .timeLimit(.minutes(1))
    )
    func requestFromBeforeTheAreaKeepsNothing() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let downloads = StubDownloadedSquares()
        let server = HeldTrailGraphServer(holding: Self.name)
        let provider = Self.provider(in: directory, server: server, downloads: downloads, clock: clock)
        let region = try #require(provider.region(containing: Self.hut))

        let earlier = Task { try await provider.prefetch(around: Self.hut) }
        await server.untilAsked()
        clock.advance(by: 60)
        downloads.install(OverpassTrailGraphDownloadsTests.square, as: Self.name, at: clock.now)
        clock.advance(by: 60)
        let asking = Task { try await provider.prefetch(around: Self.hut) }
        // Until the question has joined the request, or read the area
        // without it: the request answers only once a question that joined
        // it would be handed that answer.
        await settleDelegateHop(until: "the question to join the request or read the area") {
            if downloads.reads > 0 { return true }
            return await provider.waiterCount(for: region) >= 2
        }
        server.answer()
        try await asking.value
        try await earlier.value
        let kept = try await provider.cachedGraph(covering: [Self.hut])

        #expect(downloads.reads == 1, "the area is read for the question asked since it opened")
        #expect(kept?.edges.map(\.hikingRouteName) == ["Alpine Route"], "and stays, once the server answered")
        #expect(await provider.hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(server.requests == 1)
    }

    /// The region read out of a download, and its file then stripped of the
    /// download it was read over, as a build before this one wrote it.
    @Test("a file from before downloads were kept with it is read again out of the download once, then kept")
    func earlierFileReadAgainOnce() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let downloads = StubDownloadedSquares()
        downloads.install(OverpassTrailGraphDownloadsTests.square, as: Self.name, at: clock.now)
        clock.advance(by: 60)
        let server = StubTrailCellDatabase()
        server.fail(with: URLError(.notConnectedToInternet))
        try await Self.provider(in: directory, server: server, downloads: downloads, clock: clock)
            .prefetch(around: Self.hut)
        try Self.forgetDownloadArrival(in: directory)

        let nextLaunch = Self.provider(in: directory, server: server, downloads: downloads, clock: clock)
        #expect(await !nextLaunch.hasCompleteCachedGraph(covering: [Self.hut]), "the earlier file is not current")
        let assembled = try await nextLaunch.assembledGraph(covering: [Self.hut])
        for _ in 0 ..< 3 {
            _ = try await nextLaunch.assembledGraph(covering: [Self.hut])
        }
        let launchAfter = Self.provider(in: directory, server: server, downloads: downloads, clock: clock)
        _ = try await launchAfter.assembledGraph(covering: [Self.hut])

        #expect(assembled.failure == nil)
        #expect(assembled.graph?.edges.map(\.hikingRouteName) == ["Alpine Route"])
        #expect(await nextLaunch.hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(await launchAfter.hasCompleteCachedGraph(covering: [Self.hut]))
        #expect(downloads.reads == 2, "read again out of the download once, and kept, on disk too")
        #expect(server.requests.isEmpty)
    }

    /// Strips the download a region was read over from the one file in
    /// `directory`, as a build before this one wrote it.
    private static func forgetDownloadArrival(in directory: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let file = try #require(files.first { $0.pathExtension == OverpassCache.fileExtension })
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(object["downloadArrival"] != nil, "precondition: this build writes it")
        object["downloadArrival"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: file)
    }
}
