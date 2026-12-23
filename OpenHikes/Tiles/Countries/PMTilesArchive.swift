//
//  PMTilesArchive.swift
//  OpenHikes
//
//  One PMTiles archive on the device, read where it lies: the header and the
//  root directory once, a leaf directory when a tile first needs it, and each
//  tile's bytes straight out of the file. The format is in `PMTilesFile.swift`.
//
//  Safe from any thread, because MapKit draws on several. A read holds the lock
//  only while it finds the tile and copies its bytes out of the file, and
//  unpacks them after letting go: unpacking takes far longer, and the lock is
//  not fair, so with it inside, one thread's tiles would keep every other
//  reader waiting.
//
//  Compiled by `Scripts/offline-countries.sh` too: Foundation and
//  Synchronization only, `nonisolated` on every declaration.
//

import Foundation
import Synchronization

nonisolated final class PMTilesArchive: Sendable {
    /// Leaf directories kept in memory, tens of kilobytes each; a screen of
    /// tiles needs a handful.
    static let keptLeafDirectories = 64
    /// The format's own limit on how deep leaf directories nest.
    static let maximumDirectoryDepth = 4

    /// Unpacks a tile's bytes, given the header's tile compression.
    typealias TileUnpacking = @Sendable ([UInt8], UInt8) throws(PMTilesError) -> [UInt8]

    let header: PMTilesHeader
    private let fileSize: UInt64
    private let root: [PMTilesEntry]
    private let unpackTile: TileUnpacking
    private let state: Mutex<State>

    private struct State {
        let handle: FileHandle
        var leaves = KeptLeaves()
    }

    /// The leaf directories read, by where each starts in their section, each
    /// stamped with how many were read before it, so the oldest is the one with
    /// the lowest stamp. Not an `OrderedDictionary`, because the countries tool
    /// compiles this file without packages.
    private struct KeptLeaves {
        private var leaves: [UInt64: (entries: [PMTilesEntry], stamp: Int)] = [:]
        private var reads = 0

        /// `nil` where no leaf is kept at `offset`: a leaf can hold no entries,
        /// so an empty answer would not say which.
        subscript(offset: UInt64) -> [PMTilesEntry]? { // swiftlint:disable:this discouraged_optional_collection
            leaves[offset]?.entries
        }

        /// Keeps `entries` as the leaf at `offset`, first letting the oldest go
        /// when ``PMTilesArchive/keptLeafDirectories`` are kept already.
        mutating func keep(_ entries: [PMTilesEntry], at offset: UInt64) {
            if leaves.count >= PMTilesArchive.keptLeafDirectories,
               let oldest = leaves.min(by: { $0.value.stamp < $1.value.stamp }) {
                leaves[oldest.key] = nil
            }
            leaves[offset] = (entries, reads)
            reads += 1
        }
    }

    /// Opens the archive at `url`.
    ///
    /// - Parameter unpackTile: A suite's own, to hold a read part-way through
    ///   its unpack.
    init(contentsOf url: URL, unpackingTilesWith unpackTile: @escaping TileUnpacking = PMTilesGzip.unpacked) throws {
        let handle = try FileHandle(forReadingFrom: url)
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 0)
        let start = try handle.read(upToCount: PMTilesHeader.rootReadBytes) ?? Data()
        let parsed = try PMTilesHeader(bytes: Array(start))
        guard Self.fits(parsed.tileDataOffset, parsed.tileDataLength, in: size),
              Self.fits(parsed.leafDirectoryOffset, parsed.leafDirectoryLength, in: size),
              Self.fits(parsed.rootDirectoryOffset, parsed.rootDirectoryLength, in: size)
        else { throw PMTilesError.truncated }
        let rootEnd = Int(parsed.rootDirectoryOffset + parsed.rootDirectoryLength)
        let rootBytes: [UInt8]
        if rootEnd <= start.count {
            rootBytes = Array(start[Int(parsed.rootDirectoryOffset)..<rootEnd])
        } else {
            rootBytes = try Self.read(parsed.rootDirectoryOffset, parsed.rootDirectoryLength, from: handle, size: size)
        }
        header = parsed
        fileSize = size
        self.unpackTile = unpackTile
        root = try PMTilesDirectory.entries(
            from: PMTilesGzip.unpacked(rootBytes, compression: parsed.internalCompression)
        )
        state = Mutex(State(handle: handle))
    }

    /// The tile's bytes, unpacked, or `nil` where the archive has none.
    func tile(z: Int, x: Int, y: Int) throws(PMTilesError) -> Data? {
        // `nil` where the archive has no tile: stored bytes can be empty, so
        // an empty answer would not say which.
        // swiftlint:disable:next discouraged_optional_collection
        let stored = try state.withLock { state throws(PMTilesError) -> [UInt8]? in
            guard let entry = try entry(z: z, x: x, y: y, in: &state) else { return nil }
            return try read(entry, at: tileOffset(of: entry), in: &state)
        }
        guard let stored else { return nil }
        return Data(try unpackTile(stored, header.tileCompression))
    }

    /// Whether the archive has a tile at this address, read from its
    /// directories alone. An entry that runs past the tile data is `.corrupt`
    /// here as it is in ``tile(z:x:y:)``, so a country never claims a tile it
    /// cannot draw.
    func contains(z: Int, x: Int, y: Int) throws(PMTilesError) -> Bool {
        try state.withLock { state throws(PMTilesError) -> Bool in
            guard let entry = try entry(z: z, x: x, y: y, in: &state) else { return false }
            _ = try tileOffset(of: entry)
            return true
        }
    }

    private func tileOffset(of entry: PMTilesEntry) throws(PMTilesError) -> UInt64 {
        try Self.offset(of: entry, at: header.tileDataOffset, within: header.tileDataLength)
    }

    /// The directory entry that points at the tile's bytes, or `nil` for none.
    private func entry(z: Int, x: Int, y: Int, in state: inout State) throws(PMTilesError) -> PMTilesEntry? {
        guard z >= Int(header.minimumZoom), z <= Int(header.maximumZoom), z <= PMTilesTileID.maximumZoom,
              x >= 0, y >= 0, x < 1 << z, y < 1 << z
        else { return nil }
        let id = PMTilesTileID.id(z: z, x: x, y: y)
        var entries = root
        for _ in 0..<Self.maximumDirectoryDepth {
            guard let entry = PMTilesDirectory.entry(holding: id, in: entries) else { return nil }
            guard entry.isLeaf else { return entry }
            entries = try leaf(entry, in: &state)
        }
        throw .tooDeep
    }

    /// The leaf directory `entry` points at. The entry is checked before a kept
    /// leaf is looked up, so a second entry at the same start that runs past
    /// the leaf directories is `.corrupt` too.
    private func leaf(_ entry: PMTilesEntry, in state: inout State) throws(PMTilesError) -> [PMTilesEntry] {
        let offset = try Self.offset(of: entry, at: header.leafDirectoryOffset, within: header.leafDirectoryLength)
        if let kept = state.leaves[entry.offset] { return kept }
        let bytes = try read(entry, at: offset, in: &state)
        let entries = try PMTilesDirectory.entries(
            from: PMTilesGzip.unpacked(bytes, compression: header.internalCompression)
        )
        state.leaves.keep(entries, at: entry.offset)
        return entries
    }

    /// Where in the file the bytes `entry` points at start, in the section that
    /// starts at `base` and runs for `sectionLength`. An entry whose end passes
    /// the section is `.corrupt`, never read out of whatever follows.
    private static func offset(
        of entry: PMTilesEntry, at base: UInt64, within sectionLength: UInt64
    ) throws(PMTilesError) -> UInt64 {
        let (offset, overflow) = base.addingReportingOverflow(entry.offset)
        guard !overflow, fits(entry.offset, entry.length, in: sectionLength),
              entry.length <= UInt64(PackedEnvelope.maximumBodyBytes)
        else { throw .corrupt }
        return offset
    }

    /// The bytes `entry` points at, from the `offset` ``offset(of:at:within:)``
    /// gave.
    private func read(_ entry: PMTilesEntry, at offset: UInt64, in state: inout State) throws(PMTilesError)
        -> [UInt8] {
        do {
            return try Self.read(offset, entry.length, from: state.handle, size: fileSize)
        } catch let error as PMTilesError {
            throw error
        } catch {
            throw .truncated
        }
    }

    private static func fits(_ offset: UInt64, _ length: UInt64, in size: UInt64) -> Bool {
        let (end, overflow) = offset.addingReportingOverflow(length)
        return !overflow && end <= size
    }

    private static func read(_ offset: UInt64, _ length: UInt64, from handle: FileHandle, size: UInt64) throws
        -> [UInt8] {
        guard fits(offset, length, in: size) else { throw PMTilesError.truncated }
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: Int(length)) ?? Data()
        guard data.count == Int(length) else { throw PMTilesError.truncated }
        return Array(data)
    }
}
