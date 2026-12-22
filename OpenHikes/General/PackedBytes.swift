//
//  PackedBytes.swift
//  OpenHikes
//
//  The byte format the pre-built squares share: an envelope that says which
//  file it is and how its body is packed, and a body of unsigned LEB128
//  integers, zigzag steps and numbered strings.
//
//  Every set of squares is written in it — ``TrailCellFile``,
//  ``RouteSquareFile``, ``PlaceSquareFile``, ``TrailGraphSquareFile`` and
//  ``ElevationSquareFile`` — and all five are compiled into the tool that
//  writes them as well as into the app that reads them. So this file imports
//  Foundation and Compression and nothing of the app's, and says
//  `nonisolated` on every declaration.
//
//  Everything a reader takes is checked on the way in — a count against the
//  bytes that are left, an index against the strings, a coordinate against
//  the Earth — because what arrives here came over a network and is drawn on
//  a map.
//

import Compression
import Foundation

/// Why some bytes are not a file of the format asked for.
nonisolated enum PackedFileError: Error, Equatable {
    /// The body says something no writer of this format would.
    case corrupt
    /// The bytes stop before the file does.
    case truncated
    case unsupportedCompression(UInt8)
    case unsupportedVersion(UInt8)
    /// The first four bytes are not this format's.
    case wrongFormat
}

// MARK: - The envelope

/// Four letters, a version, how the body is packed and how long it is
/// unpacked — then the body.
nonisolated enum PackedEnvelope {
    /// How the body is packed.
    enum Method: UInt8 {
        /// Raw DEFLATE, RFC 1951 — what the system's `COMPRESSION_ZLIB` reads
        /// and writes, and what any zlib does with no header asked for.
        case deflate = 1
        /// As it is. What a body too small to shrink is written as.
        case stored = 0
    }

    /// The largest body a reader will unpack: far past any square, and small
    /// enough that a file lying about its length cannot ask for the phone's
    /// memory.
    static let maximumBodyBytes = 64 * 1024 * 1024

    /// The file: the envelope and `body`, packed when that makes it smaller.
    static func file(magic: [UInt8], version: UInt8, body: Data) -> Data {
        let packed = PackedDeflate.compressed(body)
        var file = Data(magic)
        file.append(version)
        file.append((packed == nil ? Method.stored : .deflate).rawValue)
        file.append(contentsOf: PackedVarint.bytes(of: UInt64(body.count)))
        file.append(packed ?? body)
        return file
    }

    /// The body of a file ``file(magic:version:body:)`` wrote with the same
    /// four letters and version, unpacked.
    static func body(of file: Data, magic: [UInt8], version expected: UInt8) throws -> [UInt8] {
        var envelope = PackedReader(bytes: Array(file))
        guard try envelope.readBytes(magic.count) == magic else { throw PackedFileError.wrongFormat }
        let version = try envelope.readByte()
        guard version == expected else { throw PackedFileError.unsupportedVersion(version) }
        let methodByte = try envelope.readByte()
        guard let method = Method(rawValue: methodByte) else {
            throw PackedFileError.unsupportedCompression(methodByte)
        }
        let length = try envelope.readCount(atMost: maximumBodyBytes)
        let packed = envelope.remainder
        switch method {
        case .deflate:
            // ``file(magic:version:body:)`` packs only a body packing makes
            // smaller, so never an empty one.
            guard length > 0 else { throw PackedFileError.corrupt }
            return try PackedDeflate.decompressed(packed, count: length)

        case .stored:
            guard packed.count == length else { throw PackedFileError.truncated }
            return packed
        }
    }
}

// MARK: - Integers and strings

nonisolated enum PackedVarint {
    static let payloadBits = 7
    static let payloadMask: UInt64 = 0x7F
    static let continuation: UInt8 = 0x80
    /// A 64-bit value is ten groups of seven bits at most.
    static let maximumBytes = 10

    static func bytes(of value: UInt64) -> [UInt8] {
        var remaining = value
        var bytes: [UInt8] = []
        while remaining > payloadMask {
            bytes.append(UInt8(remaining & payloadMask) | continuation)
            remaining >>= UInt64(payloadBits)
        }
        bytes.append(UInt8(remaining))
        return bytes
    }

    /// Why the bytes at a position are not an unsigned integer.
    enum DecodeFailure: Error, Equatable {
        /// The groups spell a number past `UInt64.max`, or go on past ten.
        case overflow
        /// The bytes stop while a group still says another follows.
        case truncated
    }

    /// The unsigned integer at `position` in `bytes`, read no further than
    /// `end`, with `position` moved past it.
    ///
    /// A 64-bit number has one bit left for the tenth group, and the shift
    /// that puts a group in place drops the rest without a word: a number no
    /// writer wrote would read as a smaller one, which every later check
    /// passes. So a group with bits past the top is refused, as is an
    /// eleventh. Both readers, ``PackedReader`` and the vector tiles'
    /// protobuf reader, decode through here.
    static func decode(_ bytes: [UInt8], at position: inout Int, end: Int) throws(DecodeFailure) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<maximumBytes {
            guard position < end else { throw .truncated }
            let byte = bytes[position]
            position += 1
            let payload = UInt64(byte) & payloadMask
            let shift = UInt64(index * payloadBits)
            guard payload <= UInt64.max >> shift else { throw .overflow }
            value |= payload << shift
            if byte & continuation == 0 { return value }
        }
        throw .overflow
    }

    /// A zigzag-encoded signed number: 0, 1, 2, 3 … are 0, −1, 1, −2 …
    static func zigZag(_ value: UInt64) -> Int64 {
        Int64(bitPattern: value >> 1) ^ -Int64(bitPattern: value & 1)
    }
}

nonisolated struct PackedWriter {
    var bytes: [UInt8] = []

    mutating func write(_ value: UInt64) {
        bytes.append(contentsOf: PackedVarint.bytes(of: value))
    }

    /// A signed step, zigzag-encoded: 0, −1, 1, −2 … become 0, 1, 2, 3 …
    mutating func write(step: Int64) {
        write(UInt64(bitPattern: (step << 1) ^ (step >> (Int64.bitWidth - 1))))
    }

    /// Every string of `table`, counted, each as its length and its UTF-8.
    mutating func write(strings table: PackedStringTable) {
        write(UInt64(table.all.count))
        for string in table.all {
            let text = Array(string.utf8)
            write(UInt64(text.count))
            bytes.append(contentsOf: text)
        }
    }
}

/// Numbers each distinct string in the order it is first met.
nonisolated struct PackedStringTable {
    private(set) var all: [String] = []
    private var indices: [String: UInt64] = [:]

    mutating func index(of string: String) -> UInt64 {
        if let known = indices[string] { return known }
        let index = UInt64(all.count)
        all.append(string)
        indices[string] = index
        return index
    }
}

nonisolated struct PackedReader {
    let bytes: [UInt8]
    private(set) var offset = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool { offset == bytes.count }
    var remainder: [UInt8] { Array(bytes[offset...]) }

    mutating func readByte() throws -> UInt8 {
        guard offset < bytes.count else { throw PackedFileError.truncated }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readBytes(_ count: Int) throws -> [UInt8] {
        guard count <= bytes.count - offset else { throw PackedFileError.truncated }
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }

    /// An unsigned integer, refused when its groups spell a number past
    /// `UInt64.max` (``PackedVarint/decode(_:at:end:)``).
    mutating func readVarint() throws -> UInt64 {
        do {
            return try PackedVarint.decode(bytes, at: &offset, end: bytes.count)
        } catch .truncated {
            throw PackedFileError.truncated
        } catch .overflow {
            throw PackedFileError.corrupt
        }
    }

    mutating func readStep() throws -> Int64 {
        PackedVarint.zigZag(try readVarint())
    }

    /// A count of things that follow, each of which is at least one byte —
    /// so a count past what is left is a lie, told before anything is
    /// allocated for it.
    mutating func readCount(atMost limit: Int? = nil) throws -> Int {
        let count = try readVarint()
        guard count <= UInt64(limit ?? bytes.count - offset) else { throw PackedFileError.corrupt }
        return Int(count)
    }

    mutating func readString() throws -> String {
        let text = try readBytes(readCount())
        guard let string = String(bytes: text, encoding: .utf8) else { throw PackedFileError.corrupt }
        return string
    }

    /// The strings ``PackedWriter/write(strings:)`` wrote.
    mutating func readStrings() throws -> [String] {
        try (0..<readCount()).map { _ in try readString() }
    }

    mutating func readIndexedString(_ strings: [String]) throws -> String {
        let index = try readVarint()
        guard index < UInt64(strings.count) else { throw PackedFileError.corrupt }
        return strings[Int(index)]
    }

    /// What the body of every square that holds coordinates starts with: how
    /// many units make one degree, and the strings the rest of it numbers.
    mutating func readScaleAndStrings() throws -> (scale: Int32, strings: [String]) {
        guard let scale = Int32(exactly: try readVarint()), scale > 0 else { throw PackedFileError.corrupt }
        return (scale, try readStrings())
    }

    /// A count, then each tag as the indices of its key and its value.
    mutating func readTags(_ strings: [String]) throws -> [String: String] {
        var tags: [String: String] = [:]
        for _ in try 0..<readCount() {
            let key = try readIndexedString(strings)
            tags[key] = try readIndexedString(strings)
        }
        return tags
    }
}

// MARK: - Coordinates

/// Where the last point of a body left off, which the next one steps from,
/// and how far a point may be from the equator and from Greenwich before it
/// is not one.
nonisolated struct PackedPosition {
    private static let poleDegrees: Int64 = 90
    private static let antimeridianDegrees: Int64 = 180

    private(set) var latitude: Int64 = 0
    private(set) var longitude: Int64 = 0
    private let pole: Int64
    private let antimeridian: Int64

    init(unitsPerDegree: Int32) {
        pole = Self.poleDegrees * Int64(unitsPerDegree)
        antimeridian = Self.antimeridianDegrees * Int64(unitsPerDegree)
    }

    /// The next point, or an error when it is off the Earth. The steps are
    /// added with wraparound because one is any 64-bit number a file cares to
    /// spell; the check after them is what refuses it.
    mutating func step(_ reader: inout PackedReader) throws -> (latitude: Int32, longitude: Int32) {
        latitude &+= try reader.readStep()
        longitude &+= try reader.readStep()
        return try checked(latitude, longitude)
    }

    /// The point at `latitude` and `longitude`, or an error when that is off
    /// the Earth.
    ///
    /// Held between two bounds rather than measured with `abs`: the position
    /// can stand on `Int64.min`, which has no absolute value and would stop
    /// the app where this is meant to refuse the file.
    func checked(_ latitude: Int64, _ longitude: Int64) throws -> (latitude: Int32, longitude: Int32) {
        guard (-pole...pole).contains(latitude), (-antimeridian...antimeridian).contains(longitude),
              let north = Int32(exactly: latitude), let east = Int32(exactly: longitude)
        else { throw PackedFileError.corrupt }
        return (north, east)
    }
}

// MARK: - Packing

/// Raw DEFLATE through the system's Compression framework.
nonisolated enum PackedDeflate {
    /// `body` packed, or `nil` when packing does not make it smaller — the
    /// encoder answers nothing for a result that does not fit a buffer one
    /// byte shorter than what it was given.
    static func compressed(_ body: Data) -> Data? {
        guard body.count > 1 else { return nil }
        var packed = [UInt8](repeating: 0, count: body.count - 1)
        let written = body.withUnsafeBytes { source -> Int in
            guard let input = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return packed.withUnsafeMutableBufferPointer { buffer in
                guard let output = buffer.baseAddress else { return 0 }
                return compression_encode_buffer(output, buffer.count, input, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(packed.prefix(written)) : nil
    }

    /// `packed` unpacked to exactly `count` bytes, which is what the envelope
    /// said it would be, and to the end of its stream. Anything else is not a
    /// body this format wrote. A `count` of none takes a stream that ends
    /// before its first byte, which gzip makes of an empty tile.
    ///
    /// A buffer filled to `count` proves neither: a file that understates its
    /// body leaves the rest unread and passes its first bytes off as the
    /// whole, and the one-shot decoder answers what it got out of a stream cut
    /// short as though that were all of it. So the stream is unpacked into one
    /// byte more than it was said to hold, and taken only when the decoder
    /// says it ended there, `count` bytes in.
    static func decompressed(_ packed: [UInt8], count: Int) throws -> [UInt8] {
        guard count >= 0, !packed.isEmpty else { throw PackedFileError.corrupt }
        var body = [UInt8](repeating: 0, count: count + 1)
        let written = try packed.withUnsafeBufferPointer { source in
            try body.withUnsafeMutableBufferPointer { buffer in try unpacked(source, into: buffer) }
        }
        guard written == count else { throw PackedFileError.corrupt }
        body.removeLast()
        return body
    }

    /// How many bytes the whole of `source` unpacks to, when its stream ends
    /// before `buffer` is full.
    ///
    /// The decoder can hand a body back over several calls — one that packs
    /// as tightly as a square of even steps comes 128 KB on the first call
    /// and 64 KB on each after it, measured on macOS 27 and iOS 18.6 — so it
    /// is called until it ends, fails, fills the buffer or stops moving. A
    /// stream cut short fails on the call after its last byte of output; a
    /// call that moves nothing is taken as the same answer, so that no
    /// decoder can keep the loop going for ever.
    private static func unpacked(
        _ source: UnsafeBufferPointer<UInt8>,
        into buffer: UnsafeMutableBufferPointer<UInt8>
    ) throws -> Int {
        guard let input = source.baseAddress, let output = buffer.baseAddress else { throw PackedFileError.corrupt }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { throw PackedFileError.corrupt }
        defer { compression_stream_destroy(stream) }
        stream.pointee.src_ptr = input
        stream.pointee.src_size = source.count
        stream.pointee.dst_ptr = output
        stream.pointee.dst_size = buffer.count
        let finalize = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
        var status = COMPRESSION_STATUS_OK
        var moved = true
        while status == COMPRESSION_STATUS_OK, moved, stream.pointee.dst_size > 0 {
            let left = (stream.pointee.src_size, stream.pointee.dst_size)
            status = compression_stream_process(stream, finalize)
            moved = left != (stream.pointee.src_size, stream.pointee.dst_size)
        }
        guard status == COMPRESSION_STATUS_END else { throw PackedFileError.corrupt }
        return buffer.count - stream.pointee.dst_size
    }
}
