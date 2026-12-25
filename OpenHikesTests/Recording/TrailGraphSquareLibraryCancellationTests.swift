//
//  TrailGraphSquareLibraryCancellationTests.swift
//  OpenHikesTests
//
//  What happens to the request for a square when the region asking for it is
//  given up on: it ends, and the square is not taken for one that failed. The
//  square's half of `OverpassTrailGraphCancellationTests.swift`.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

/// A tile server holding one square, whose every request waits at the gate.
nonisolated private final class GatedSquareServer: TrailCellFetching, Sendable {
    let gate = CancellableRequestGate()
    private let name: String
    private let cell: TrailCellFetch.Cell

    init(holding cell: TrailCellFetch.Cell, as name: String) {
        self.cell = cell
        self.name = name
    }

    @concurrent
    func fetch(cellsNamed names: [String]) async throws -> TrailCellFetch {
        try await gate.pass()
        var cells: [String: TrailCellFetch.Cell] = [:]
        for asked in names {
            cells[asked] = asked == name ? cell : .absent
        }
        return TrailCellFetch(manifest: .complete, cells: cells)
    }
}

@Suite("Trail graph square library cancellation")
struct TrailGraphSquareLibraryCancellationTests {
    private static let region = TrailGraphSquareLibraryTests.region

    private static func makeServer() -> GatedSquareServer {
        GatedSquareServer(
            holding: TrailGraphSquareLibraryTests.found([TrailGraphSquareLibraryTests.localPath]),
            as: TrailGraphSquareLibraryTests.squareName
        )
    }

    private static func scratchDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("graph-square-cancel-\(UUID().uuidString)")
    }

    @Test("a region given up on before it asks starts no request", .timeLimit(.minutes(1)))
    func aRegionGivenUpOnAsksNothing() async {
        let server = Self.makeServer()
        let library = TrailGraphSquareLibrary(server: server)

        let answer = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await library.graph(for: Self.region)
        }.value

        #expect(answer == nil)
        #expect(await server.gate.startedCount == 0)
    }

    /// The request cancelled under a region may throw, or hand back the
    /// square as one that could not be read. Taken for a failure, either
    /// would send the region to Overpass for the next minute.
    @Test("a region given up on while its square is out does not leave the square alone", arguments: [false, true])
    func aRegionGivenUpOnIsNoFailure(answering: Bool) async {
        let square = TrailGraphSquareLibraryTests.squareName
        let server = StubSquareServer(cells: [square: .failed])
        server.cancelCallers(answering: answering)
        let library = TrailGraphSquareLibrary(server: server)

        let first = await Task { await library.graph(for: Self.region) }.value
        let second = await Task { await library.graph(for: Self.region) }.value

        #expect(first == nil)
        #expect(second == nil)
        #expect(server.requests == [[square], [square]])
    }

    /// Stop cancels a recording's prefetches, and the region's task cancelled
    /// under them has to reach the square's request. Asked for again, the
    /// region is read from the square, not from Overpass.
    @Test(
        "stopping a provider's prefetch ends the request for its square, which is asked for again",
        .timeLimit(.minutes(1))
    )
    func aStoppedPrefetchEndsTheRequest() async throws {
        let directory = Self.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = Self.makeServer()
        let provider = OverpassTrailGraphProvider(
            directory: directory,
            squares: TrailGraphSquareLibrary(server: server),
            transport: { _ in
                Issue.record("a region given up on asked Overpass")
                throw URLError(.cancelled)
            }
        )
        let hut = CLLocationCoordinate2D(latitude: 47.63, longitude: 12.86)

        let prefetch = Task { try await provider.prefetch(around: hut) }
        await settleDelegateHop(until: "the request") { await server.gate.startedCount == 1 }

        prefetch.cancel()
        await settleDelegateHop(until: "the request to hear of it") { await server.gate.cancelledCount == 1 }
        await server.gate.release()
        let result = await prefetch.result

        #expect(throws: (any Error).self) { try result.get() }
        #expect(await server.gate.completedCount == 0)
        #expect(await provider.isKept(around: hut) == false)

        try await provider.prefetch(around: hut)
        #expect(await server.gate.completedCount == 1)
        #expect(await provider.isKept(around: hut))
    }
}
