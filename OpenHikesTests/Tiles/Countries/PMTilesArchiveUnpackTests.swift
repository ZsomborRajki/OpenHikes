//
//  PMTilesArchiveUnpackTests.swift
//  OpenHikesTests
//
//  A downloaded country's tiles are gzip, as the planet packs them, and the
//  archive unpacks each one after letting go of the lock that guards its
//  file (#1713). A read part-way through unpacking a tile holds up neither a
//  second drawing of the same country nor auto-save asking what the country
//  covers. Before, both waited for the unpack, and the lock is not fair, so
//  behind a screen of tiles they waited for every one of them.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

/// The archive's unpack, holding the tile whose stored bytes are `held` until
/// the suite lets it through, so a read stays part-way through its unpack
/// while the suite asks the archive something else.
///
/// The wait is bounded: a suite kept from ``open()`` by a read held up behind
/// this one leaves no thread parked. The unpack goes on once the bound passes,
/// and says so.
nonisolated private final class HeldTileUnpack: Sendable {
    private let held: [UInt8]
    private let entered = Mutex(false)
    private let waitedOut = Mutex(false)
    private let release = DispatchSemaphore(value: 0)

    init(holding held: [UInt8]) {
        self.held = held
    }

    /// Whether the held tile's unpack has begun.
    var hasEntered: Bool { entered.withLock { $0 } }

    /// Whether the held unpack went on because its bound passed, rather than
    /// because the suite let it through.
    var outlastedItsHold: Bool { waitedOut.withLock { $0 } }

    func unpacked(_ bytes: [UInt8], compression: UInt8) throws(PMTilesError) -> [UInt8] {
        if bytes == held {
            entered.withLock { $0 = true }
            if release.wait(timeout: .now() + 10) == .timedOut {
                waitedOut.withLock { $0 = true }
            }
        }
        return try PMTilesGzip.unpacked(bytes, compression: compression)
    }

    func open() {
        release.signal()
    }
}

@Suite("PMTiles archive unpacking")
struct PMTilesArchiveUnpackTests {
    /// `gzip.compress(b"hello", mtime=0)`, as `PMTilesFileTests` has it.
    private static let hello: [UInt8] = [
        0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xCB, 0x48, 0xCD,
        0xC9, 0xC9, 0x07, 0x00, 0x86, 0xA6, 0x10, 0x36, 0x05, 0x00, 0x00, 0x00,
    ]

    @Test("a gzip tile comes back unpacked, and a damaged one is refused")
    func unpacksGzipTiles() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "packed.pmtiles")
            let tiles = [
                VectorTileAddress(z: 0, x: 0, y: 0): Data(Self.hello),
                VectorTileAddress(z: 1, x: 1, y: 0): Data(Self.hello.prefix(12)),
            ]
            try OfflineCountryFixture.archive(tiles, maximumZoom: 1, tileCompression: .gzip).write(to: url)
            let archive = try PMTilesArchive(contentsOf: url)

            #expect(try archive.tile(z: 0, x: 0, y: 0) == Data("hello".utf8))
            #expect(throws: PMTilesError.corrupt) { try archive.tile(z: 1, x: 1, y: 0) }
            #expect(try archive.tile(z: 1, x: 0, y: 0) == nil)
            // A tile refused while it unpacked leaves the archive answering.
            #expect(try archive.contains(z: 1, x: 1, y: 0))
            #expect(try archive.tile(z: 0, x: 0, y: 0) == Data("hello".utf8))
        }
    }

    /// The second read and the question are asked while the first read is
    /// held in its unpack, and the first is let through only once both have
    /// answered. Were the unpack still under the lock, they would answer
    /// only when the hold gave up, which the hold records. The tiles are
    /// stored as they are, because what is held is where the unpack runs,
    /// not what it does.
    @Test("a tile part-way through its unpack holds up no other read of the same archive")
    func unpacksOutsideTheLock() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "held.pmtiles")
            let tiles = [
                VectorTileAddress(z: 0, x: 0, y: 0): Data("held".utf8),
                VectorTileAddress(z: 1, x: 1, y: 0): Data("beside".utf8),
            ]
            try OfflineCountryFixture.archive(tiles, maximumZoom: 1).write(to: url)
            let unpack = HeldTileUnpack(holding: Array("held".utf8))
            let archive = try PMTilesArchive(contentsOf: url, unpackingTilesWith: unpack.unpacked)

            let heldRead = Task.detached { try archive.tile(z: 0, x: 0, y: 0) }
            await settleDelegateHop(until: "the first read to reach its unpack") { unpack.hasEntered }

            let beside = try await Self.askBeside(archive)
            unpack.open()

            #expect(beside.covers)
            #expect(beside.tile == Data("beside".utf8))
            #expect(try await heldRead.value == Data("held".utf8))
            #expect(!unpack.outlastedItsHold, "the read beside it waited until the held unpack gave up its hold")
        }
    }

    /// Whether the archive has the held tile, and the bytes of the other one,
    /// asked off the main actor, which a lock held through the unpack would
    /// otherwise block.
    @concurrent
    private static func askBeside(_ archive: PMTilesArchive) async throws -> (covers: Bool, tile: Data?) {
        (try archive.contains(z: 0, x: 0, y: 0), try archive.tile(z: 1, x: 1, y: 0))
    }
}
