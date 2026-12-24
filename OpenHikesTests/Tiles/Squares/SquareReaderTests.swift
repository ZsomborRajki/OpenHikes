//
//  SquareReaderTests.swift
//  OpenHikesTests
//
//  What every set of squares is read by: which squares are asked for, what
//  is kept, and that a square that failed is never read as an empty one. What
//  a library makes of the answer is its own suite's.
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
        store: OverpassFileStore<Data>? = nil,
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

    private static func withStore(_ body: (OverpassFileStore<Data>) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("reader-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(OverpassFileStore(directory: directory, maximumFiles: 10, clock: TestClock().read))
    }

    /// The set here is the heights', whose empty square is `nil` and kept as
    /// no bytes: the one a failure could most easily be taken for.
    @Test("a square that failed, or came as no square, is missing, and what arrived beside it is kept")
    func failureIsNeverEmpty() async throws {
        try await Self.withStore { store in
            let hill = Data("hill".utf8)
            let database = StubTrailCellDatabase(cells: [
                "here": .found(hill), "failed": .failed, "broken": .found(Self.broken), "blank": .found(Data()),
            ])

            let reading = try await Self.reader(database, store: store)
                .read(["here", "sea", "failed", "broken", "blank"])

            #expect(reading.files == ["here": "hill", "sea": nil])
            #expect(reading.shortfall == .unreachable)
            #expect(store.value(named: "here") == hill)
            #expect(store.value(named: "sea") == Data())
            #expect(["failed", "broken", "blank"].allSatisfy { store.value(named: $0) == nil })
        }
    }

    @Test(
        "an answer a later build may be about to replace is read at once, and kept only if none does",
        .timeLimit(.minutes(1)),
        arguments: [true, false]
    )
    func anAnswerToBeConfirmed(isConfirmed: Bool) async throws {
        try await Self.withStore { store in
            let (gate, opener) = AsyncStream.makeStream(of: Void.self)
            let database = StubTrailCellDatabase(confirmation: Task {
                for await _ in gate { break }
                return isConfirmed
            })

            let reading = try await Self.reader(database, store: store).fetch(["sea"])
            #expect(reading.files == ["sea": nil])
            #expect(store.value(named: "sea") == nil)

            opener.yield()
            await reading.laterWrite?.value
            #expect(store.value(named: "sea") == (isConfirmed ? Data() : nil))
        }
    }

    @Test("no listed archive is uncovered, and a list or a request that failed is unreachable; nothing is kept")
    func whyNothingWasRead() async throws {
        try await Self.withStore { store in
            let cells = ["here": TrailCellFetch.Cell.found(Data("hill".utf8))]
            let offline = StubTrailCellDatabase(cells: cells)
            offline.fail(with: URLError(.notConnectedToInternet))
            let failures: [(StubTrailCellDatabase, SquareReader<String?>.Shortfall)] = [
                (StubTrailCellDatabase(manifest: .absent, cells: cells), .uncovered),
                (StubTrailCellDatabase(manifest: .unread, cells: cells), .unreachable),
                (offline, .unreachable),
            ]

            for (database, shortfall) in failures {
                let reading = try await Self.reader(database, store: store).read(["here", "sea"])

                #expect(reading.files.isEmpty)
                #expect(reading.shortfall == shortfall)
                #expect(["here", "sea"].allSatisfy { store.value(named: $0) == nil })
            }
        }
    }

    @Test("only the squares no download or kept copy holds are asked for")
    func onlyTheRestAreAskedFor() async throws {
        try await Self.withStore { store in
            store.save([(name: "kept", value: Data("wood".utf8))])
            let database = StubTrailCellDatabase(cells: ["asked": .found(Data("lake".utf8))])
            let downloads = StubDownloadedSquares(["brought": Data("hill".utf8)])

            let reading = try await Self.reader(database, downloads: downloads, store: store)
                .read(["brought", "kept", "asked"])

            #expect(reading.files == ["brought": "hill", "kept": "wood", "asked": "lake"])
            #expect(reading.shortfall == nil)
            #expect(database.requests == [["asked"]])
            #expect(store.value(named: "brought") == nil)
        }
    }

    @Test("a kept empty square is read as one, and a download's blank or broken one is asked for")
    func unreadableDownloadIsNotEmpty() async throws {
        try await Self.withStore { store in
            store.save([(name: "sea", value: Data())])
            let database = StubTrailCellDatabase(cells: [
                "blank": .found(Data("hill".utf8)), "broken": .found(Data("lake".utf8)),
            ])
            let downloads = StubDownloadedSquares(["blank": Data(), "broken": Self.broken])

            let reading = try await Self.reader(database, downloads: downloads, store: store)
                .read(["sea", "blank", "broken"])

            #expect(reading.files == ["sea": nil, "blank": "hill", "broken": "lake"])
            #expect(reading.shortfall == nil)
            #expect(database.requests == [["blank", "broken"]])
        }
    }

    @Test("a downloaded square is read ahead of a kept one, and never copied into the store")
    func downloadsAreNotKept() async throws {
        try await Self.withStore { store in
            let kept = Data("kept".utf8)
            store.save([(name: "here", value: kept)])
            let database = StubTrailCellDatabase()
            let downloads = StubDownloadedSquares(["here": Data("hill".utf8)])

            let reading = try await Self.reader(database, downloads: downloads, store: store).read(["here"])

            #expect(reading.files == ["here": "hill"])
            #expect(reading.downloaded == 1)
            #expect(database.requests.isEmpty)
            #expect(store.value(named: "here") == kept)
        }
    }

    @Test("a square that does not read ends no request after it, and one that did not arrive ends them all")
    func whatEndsTheRequests() async throws {
        let database = StubTrailCellDatabase(cells: ["a": .found(Self.broken), "b": .failed])
        let reader = Self.reader(database, maximumPerRequest: 1)

        let unreadable = try await reader.read(["a", "sea"])
        let unreachable = try await reader.read(["a", "b", "sea"])

        #expect(database.requests == [["a"], ["sea"], ["a"], ["b"]])
        #expect(unreadable.files == ["sea": nil])
        #expect(unreadable.shortfall == .unreadable)
        #expect(unreachable.files.isEmpty)
        #expect(unreachable.shortfall == .unreachable)
        #expect(unreachable.asked == 3)
    }
}
