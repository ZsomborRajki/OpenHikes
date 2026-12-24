//
//  SquareReaderTests.swift
//  OpenHikesTests
//
//  What every set of squares is read by: which squares are asked for, what
//  is kept, and that a square that failed is never read as an empty one.
//
//  The server, the downloads and the directory are the case's own, for the
//  reason the repository's *Deliberate test seams* section gives.
//

import Foundation
@testable import OpenHikes
import os
import Testing

@Suite("Square reader")
struct SquareReaderTests {
    /// A square whose bytes are its text, and any text but `broken` a file.
    private static func reader(
        _ database: StubTrailCellDatabase,
        downloads: StubDownloadedSquares? = nil,
        store: TrailCellStore? = nil,
        maximumPerRequest: Int? = nil
    ) -> SquareReader<String?> {
        SquareReader(
            set: .elevation,
            server: database,
            downloads: downloads,
            store: store,
            maximumPerRequest: maximumPerRequest,
            empty: (file: nil, bytes: Data()),
            logger: Logger(subsystem: "OpenHikesTests", category: "SquareReader")
        ) { _, bytes in
            guard !bytes.isEmpty, bytes != broken else { throw PackedFileError.corrupt }
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    nonisolated private static let broken = Data("broken".utf8)

    private static func withStore(_ body: (TrailCellStore) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("reader-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(TrailCellStore(directory: directory, clock: TestClock().read))
    }

    /// The set here is the heights', whose empty square is `nil` and kept as
    /// no bytes: the one a failure could most easily be taken for.
    @Test("a square that failed, or came as no square, is missing, and only one with no tile is empty")
    func failureIsNeverEmpty() async throws {
        try await Self.withStore { store in
            let database = StubTrailCellDatabase(cells: [
                "failed": .failed, "broken": .found(Self.broken), "blank": .found(Data()),
            ])

            let reading = try await Self.reader(database, store: store).read(["sea", "failed", "broken", "blank"])

            #expect(reading.files == ["sea": nil])
            #expect(reading.shortfall == .unreachable)
            #expect(store.bytes(ofCellNamed: "sea") == Data())
            #expect(["failed", "broken", "blank"].allSatisfy { store.bytes(ofCellNamed: $0) == nil })
        }
    }

    @Test("an answer a later build may be about to replace is read, and not kept")
    func anAnswerNotToBeKept() async throws {
        try await Self.withStore { store in
            let answer = TrailCellFetch(manifest: .complete, cells: ["sea": .absent], mayBeKept: false)

            let reading = Self.reader(StubTrailCellDatabase(), store: store).sort(answer, named: ["sea"])

            #expect(reading.files == ["sea": nil])
            #expect(store.bytes(ofCellNamed: "sea") == nil)
        }
    }

    @Test("a kept empty square is read as one, and a download's blank one is asked for")
    func blankDownloadIsNotEmpty() async throws {
        try await Self.withStore { store in
            store.save([(name: "sea", bytes: Data())])
            let database = StubTrailCellDatabase(cells: ["blank": .found(Data("hill".utf8))])
            let downloads = StubDownloadedSquares(["blank": Data()])

            let reading = try await Self.reader(database, downloads: downloads, store: store).read(["sea", "blank"])

            #expect(reading.files == ["sea": nil, "blank": "hill"])
            #expect(reading.shortfall == nil)
            #expect(database.requests == [["blank"]])
        }
    }

    @Test("a downloaded square is read ahead of a kept one, and never copied into the store")
    func downloadsAreNotKept() async throws {
        try await Self.withStore { store in
            let database = StubTrailCellDatabase()
            let downloads = StubDownloadedSquares(["here": Data("hill".utf8)])

            let reading = try await Self.reader(database, downloads: downloads, store: store).read(["here"])

            #expect(reading.files == ["here": "hill"])
            #expect(reading.downloaded == 1)
            #expect(database.requests.isEmpty)
            #expect(store.bytes(ofCellNamed: "here") == nil)
        }
    }

    @Test("a square that does not read ends no request after it, and one that did not arrive ends them all")
    func whatEndsTheRequests() async throws {
        let database = StubTrailCellDatabase(cells: ["a": .found(Self.broken), "b": .failed])

        let reading = try await Self.reader(database, maximumPerRequest: 1).read(["a", "b", "c"])

        #expect(database.requests == [["a"], ["b"]])
        #expect(reading.files.isEmpty)
        #expect(reading.shortfall == .unreachable)
        #expect(reading.asked == 3)
    }
}
