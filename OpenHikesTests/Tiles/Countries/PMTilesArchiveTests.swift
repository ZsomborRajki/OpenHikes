//
//  PMTilesArchiveTests.swift
//  OpenHikesTests
//
//  A downloaded country read where it lies: a tile out of the root
//  directory, one behind a leaf, none where the archive has none, the leaf
//  directories kept up to their limit with the oldest going first, a
//  damaged file refused when it is opened rather than drawn wrong, and an
//  entry that runs past its section refused rather than read out of the
//  next one, by a read, by auto-save's question and beside a kept leaf.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("PMTiles archive")
struct PMTilesArchiveTests {
    @Test("a tile comes back as it was written, and a missing one as nothing")
    func readsTiles() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "small.pmtiles")
            let tiles = [
                VectorTileAddress(z: 0, x: 0, y: 0): Data("world".utf8),
                VectorTileAddress(z: 3, x: 4, y: 2): Data("4/2".utf8),
            ]
            try OfflineCountryFixture.archive(tiles, maximumZoom: 3).write(to: url)
            let archive = try PMTilesArchive(contentsOf: url)

            #expect(try archive.tile(z: 0, x: 0, y: 0) == Data("world".utf8))
            #expect(try archive.tile(z: 3, x: 4, y: 2) == Data("4/2".utf8))
            #expect(try archive.tile(z: 3, x: 4, y: 3) == nil)
            // Beyond the archive's zooms, and off the edge of the world.
            #expect(try archive.tile(z: 4, x: 8, y: 4) == nil)
            #expect(try archive.tile(z: 3, x: 8, y: 0) == nil)

            // What auto-save asks of a downloaded country, from the
            // directories alone, agrees.
            #expect(try archive.contains(z: 3, x: 4, y: 2))
            #expect(try !archive.contains(z: 3, x: 4, y: 3))
            #expect(try !archive.contains(z: 4, x: 8, y: 4))
        }
    }

    /// Every tile of zooms 0 to 7 is more entries than a 16 KiB root holds,
    /// which is what a country's archive always is.
    @Test("a tile behind a leaf directory is found")
    func readsThroughLeaves() async throws {
        var tiles: [VectorTileAddress: Data] = [:]
        for zoom in 0...7 {
            for x in 0..<1 << zoom {
                for y in 0..<1 << zoom {
                    tiles[VectorTileAddress(z: zoom, x: x, y: y)] = Data("\(zoom)/\(x)/\(y)".utf8)
                }
            }
        }
        let bytes = OfflineCountryFixture.archive(tiles, maximumZoom: 7)
        let entries = tiles.keys
            .map { PMTilesTileID.id(z: $0.z, x: $0.x, y: $0.y) }
            .sorted()
            .map { PMTilesEntry(tileID: $0, offset: 0, length: 1, runLength: 1) }
        #expect(!PMTilesLayout.directories(for: entries).leaves.isEmpty)

        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "world.pmtiles")
            try bytes.write(to: url)
            let archive = try PMTilesArchive(contentsOf: url)

            for address in [VectorTileAddress(z: 7, x: 70, y: 45), VectorTileAddress(z: 7, x: 127, y: 127)] {
                let tile = try #require(try archive.tile(z: address.z, x: address.x, y: address.y))
                #expect(String(bytes: tile, encoding: .utf8) == "\(address.z)/\(address.x)/\(address.y)")
                #expect(try archive.contains(z: address.z, x: address.x, y: address.y))
            }
        }
    }

    /// One leaf more than the archive keeps, each read once in order, then
    /// the first again. Every leaf directory is then blanked on disk, so a
    /// tile still answers only where the archive kept its leaf, and a leaf
    /// that went is read again from the blanked bytes, which hold nothing.
    @Test("the leaf directory read first goes first, and is read again when it is asked for")
    func evictsTheOldestLeaf() async throws {
        let kept = PMTilesArchive.keptLeafDirectories
        let (bytes, tiles) = Self.archive(ofLeaves: kept + 1)
        try #require(tiles.count == kept + 1)

        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "leaves.pmtiles")
            try bytes.write(to: url)
            let archive = try PMTilesArchive(contentsOf: url)

            // The last of these lets the first go, and the first, read
            // again, lets the second go.
            for tile in tiles + [tiles[0]] {
                #expect(try archive.tile(z: tile.z, x: tile.x, y: tile.y) == Self.bytes(of: tile))
            }

            let file = try FileHandle(forWritingTo: url)
            try file.seek(toOffset: archive.header.leafDirectoryOffset)
            try file.write(contentsOf: Data(count: Int(archive.header.leafDirectoryLength)))
            try file.close()

            for tile in [tiles[0]] + tiles.dropFirst(2) {
                #expect(try archive.tile(z: tile.z, x: tile.x, y: tile.y) == Self.bytes(of: tile))
            }
            #expect(try archive.tile(z: tiles[1].z, x: tiles[1].x, y: tiles[1].y) == nil)
        }
    }

    /// A download cut short, or a file overwritten under its name: the
    /// directories point past the end, which no read may follow.
    @Test("an archive cut short is refused when it is opened")
    func truncated() async throws {
        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "short.pmtiles")
            let whole = OfflineCountryFixture.archive(
                [VectorTileAddress(z: 0, x: 0, y: 0): Data(repeating: 7, count: 1000)],
                maximumZoom: 0
            )
            try whole.prefix(whole.count - 10).write(to: url)

            #expect(throws: PMTilesError.truncated) { try PMTilesArchive(contentsOf: url) }
        }
    }

    /// An uncompressed archive whose one tile entry runs past the end of its
    /// tile data into the metadata that follows it, bytes still in the file:
    /// only the section's end can refuse it.
    @Test("a tile entry that runs past the tile data is refused, never read out of the next section")
    func tilePastItsSection() async throws {
        let data = Array("tile".utf8)
        let metadata = Array("{}  ".utf8)
        let root = PMTilesDirectory.bytes(of: [
            PMTilesEntry(tileID: 0, offset: 0, length: UInt64(data.count + metadata.count), runLength: 1),
        ])
        var header = PMTilesHeader()
        header.tileType = 1
        header.rootDirectoryOffset = UInt64(PMTilesHeader.byteCount)
        header.rootDirectoryLength = UInt64(root.count)
        header.tileDataOffset = header.rootDirectoryOffset + header.rootDirectoryLength
        header.tileDataLength = UInt64(data.count)
        header.metadataOffset = header.tileDataOffset + header.tileDataLength
        header.metadataLength = UInt64(metadata.count)
        header.leafDirectoryOffset = header.metadataOffset + header.metadataLength

        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "overrun.pmtiles")
            try Data(header.bytes + root + data + metadata).write(to: url)
            let archive = try PMTilesArchive(contentsOf: url)

            #expect(throws: PMTilesError.corrupt) { try archive.tile(z: 0, x: 0, y: 0) }
            // Auto-save's question gets the same answer, so a country never
            // claims a tile it cannot draw.
            #expect(throws: PMTilesError.corrupt) { try archive.contains(z: 0, x: 0, y: 0) }
        }
    }

    /// Two leaf entries in the root start at the same place, the second
    /// running past the leaf directories into the tile data that follows,
    /// bytes still in the file. The first is read and kept; the second must
    /// still be held to its section rather than answered from the kept leaf.
    @Test("a leaf entry that runs past the leaf directories is refused even where a leaf at its start is kept")
    func leafPastItsSectionBesideAKeptLeaf() async throws {
        let data = Array("tile".utf8)
        let leaf = PMTilesDirectory.bytes(of: [
            PMTilesEntry(tileID: 0, offset: 0, length: UInt64(data.count), runLength: 1),
        ])
        let farID = PMTilesTileID.id(z: 2, x: 3, y: 3)
        let root = PMTilesDirectory.bytes(of: [
            PMTilesEntry(tileID: 0, offset: 0, length: UInt64(leaf.count), runLength: 0),
            PMTilesEntry(tileID: farID, offset: 0, length: UInt64(leaf.count + data.count), runLength: 0),
        ])
        var header = PMTilesHeader()
        header.tileType = 1
        header.maximumZoom = 2
        header.rootDirectoryOffset = UInt64(PMTilesHeader.byteCount)
        header.rootDirectoryLength = UInt64(root.count)
        header.metadataOffset = header.rootDirectoryOffset + header.rootDirectoryLength
        header.leafDirectoryOffset = header.metadataOffset
        header.leafDirectoryLength = UInt64(leaf.count)
        header.tileDataOffset = header.leafDirectoryOffset + header.leafDirectoryLength
        header.tileDataLength = UInt64(data.count)

        try await OfflineCountryFixture.withDirectory { directory in
            let url = directory.appending(path: "leaf-overrun.pmtiles")
            try Data(header.bytes + root + leaf + data).write(to: url)
            let archive = try PMTilesArchive(contentsOf: url)

            #expect(try archive.tile(z: 0, x: 0, y: 0) == Data(data))
            #expect(throws: PMTilesError.corrupt) { try archive.tile(z: 2, x: 3, y: 3) }
            #expect(throws: PMTilesError.corrupt) { try archive.contains(z: 2, x: 3, y: 3) }
        }
    }

    /// A tile's bytes in ``archive(ofLeaves:)``: its address.
    private static func bytes(of tile: VectorTileAddress) -> Data {
        Data("\(tile.z)/\(tile.x)/\(tile.y)".utf8)
    }

    /// An archive whose root points at `count` leaf directories, each
    /// holding one tile of zoom 4, the first `count` of the zoom by id: as
    /// many leaves as a writer would give hundreds of thousands of tiles,
    /// in a few kilobytes.
    private static func archive(ofLeaves count: Int) -> (bytes: Data, tiles: [VectorTileAddress]) {
        let zoom = 4
        let tiles = (0..<1 << zoom)
            .flatMap { x in (0..<1 << zoom).map { y in VectorTileAddress(z: zoom, x: x, y: y) } }
            .map { (id: PMTilesTileID.id(z: $0.z, x: $0.x, y: $0.y), address: $0) }
            .sorted { $0.id < $1.id }
            .prefix(count)
        var data: [UInt8] = []
        var leaves: [UInt8] = []
        var pointers: [PMTilesEntry] = []
        for tile in tiles {
            let content = Array(Self.bytes(of: tile.address))
            let entry = PMTilesEntry(
                tileID: tile.id, offset: UInt64(data.count), length: UInt64(content.count), runLength: 1
            )
            let leaf = PMTilesDirectory.bytes(of: [entry])
            pointers.append(
                PMTilesEntry(tileID: tile.id, offset: UInt64(leaves.count), length: UInt64(leaf.count), runLength: 0)
            )
            leaves += leaf
            data += content
        }
        let root = PMTilesDirectory.bytes(of: pointers)
        var header = PMTilesHeader()
        header.maximumZoom = UInt8(zoom)
        header.tileType = 1
        header.rootDirectoryOffset = UInt64(PMTilesHeader.byteCount)
        header.rootDirectoryLength = UInt64(root.count)
        header.metadataOffset = header.rootDirectoryOffset + header.rootDirectoryLength
        header.leafDirectoryOffset = header.metadataOffset
        header.leafDirectoryLength = UInt64(leaves.count)
        header.tileDataOffset = header.leafDirectoryOffset + header.leafDirectoryLength
        header.tileDataLength = UInt64(data.count)
        return (Data(header.bytes + root + leaves + data), tiles.map(\.address))
    }
}
