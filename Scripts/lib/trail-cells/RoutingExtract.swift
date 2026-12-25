//
//  RoutingExtract.swift
//  trail-cells
//
//  Reading the routing graph's ways and spooling them by square for
//  `RoutingGraphBuild`.
//

import Foundation

extension RoutingGraphBuild {
    /// What one line of the ways came to.
    enum Read {
        /// Not a way, or not one of the highways asked for.
        case other
        case notWalkable
        /// A node of it had no position: it runs out of the extract.
        case withoutPositions
        /// A single node, which is no segment of the graph.
        case tooShort
        case way(TrailGraphSquareFile.Way)
    }

    /// One line of osmium's ways as the graph keeps it: a way whose
    /// `highway` is one of `highways` and that may be walked, with its
    /// nodes' ids and positions, the tags an edge keeps, and the name of a
    /// hiking route it is part of.
    static func read(
        _ line: UnsafeBufferPointer<UInt8>,
        keeping highways: Set<String>,
        names: [Int64: String]
    ) throws -> Read {
        guard let way = try OPL.way(
            line,
            scale: TrailGraphSquareFile.standardCoordinateScale,
            readsTags: true,
            readsNodeIDs: true
        ),
            let highway = way.tags["highway"], highways.contains(highway)
        else { return .other }
        guard TrailGraphSquareFile.permitsWalking(way.tags) else { return .notWalkable }
        guard let points = way.points, points.count == way.nodeIDs.count else { return .withoutPositions }
        guard points.count > 1 else { return .tooShort }
        var tags: [TrailGraphSquareFile.Tag: String] = [:]
        for tag in TrailGraphSquareFile.Tag.allCases {
            tags[tag] = tag.key.flatMap { way.tags[$0] }
        }
        tags[.hikingRoute] = names[way.id]
        return .way(TrailGraphSquareFile.Way(
            id: way.id,
            highway: highway,
            tags: tags,
            nodes: zip(way.nodeIDs, points).map { id, point in
                TrailGraphSquareFile.Node(id: id, latitude: point.latitude, longitude: point.longitude)
            }
        ))
    }

    /// The hiking route name of every way a hiking relation names. osmium
    /// hands over a matching relation's member relations too, whatever they
    /// are, so the tags are asked about again here.
    static func hikingRouteNames(at path: String) throws -> [Int64: String] {
        var names: [Int64: String] = [:]
        try OPLFile(path: path).forEachLine { line in
            guard let relation = try OPL.relation(line),
                  let name = TrailGraphSquareFile.hikingRouteName(relation.tags)
            else { return }
            for member in relation.members where member.kind == UInt8(ascii: "w") {
                names[member.ref] = TrailGraphSquareFile.hikingRouteName(of: [names[member.ref], name].compactMap(\.self))
            }
        }
        return names
    }
}

// MARK: - Spooling

/// Each square's ways as they are read, a few gigabytes in memory at a time
/// and the rest appended to a file a square.
final class Spool {
    private static let flushBytes = 2 << 30

    private let directory: URL
    private var buffers: [TrailGraphSquare: [UInt8]] = [:]
    private var buffered = 0
    private(set) var squares: Set<TrailGraphSquare> = []

    init(directory: URL) throws {
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
    }

    func append(_ record: [UInt8], to square: TrailGraphSquare) throws {
        buffers[square, default: []].append(contentsOf: record)
        squares.insert(square)
        buffered += record.count
        if buffered >= Self.flushBytes { try flush() }
    }

    /// Appends every buffer to its square's file and empties them.
    func flush() throws {
        for (square, bytes) in buffers {
            let url = file(of: square)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: bytes)
            try handle.close()
        }
        buffers = [:]
        buffered = 0
    }

    /// What reads the spool back, from as many tasks at once as there are.
    var reader: SpoolReader { SpoolReader(directory: directory) }

    private func file(of square: TrailGraphSquare) -> URL {
        reader.file(of: square)
    }
}

/// A flushed spool's squares, read back.
struct SpoolReader: Sendable {
    let directory: URL

    /// The ways spooled for `square`, in the order they were read.
    func ways(of square: TrailGraphSquare) throws -> [TrailGraphSquareFile.Way] {
        var reader = PackedReader(bytes: Array(try Data(contentsOf: file(of: square))))
        var ways: [TrailGraphSquareFile.Way] = []
        while !reader.isAtEnd {
            ways.append(try SpoolRecord.decoded(&reader))
        }
        return ways
    }

    /// How many bytes are spooled for `square`.
    func bytes(of square: TrailGraphSquare) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file(of: square).path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    func file(of square: TrailGraphSquare) -> URL {
        directory.appendingPathComponent("\(square.x)_\(square.y).spool")
    }
}

/// One way as the spool holds it: every number whole, so a record can be
/// copied into any number of squares as it is.
enum SpoolRecord {
    static func encoded(_ way: TrailGraphSquareFile.Way) -> [UInt8] {
        var writer = PackedWriter()
        writer.write(step: way.id)
        write(way.highway, to: &writer)
        writer.write(UInt64(way.tags.count))
        for (tag, value) in way.tags.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            writer.write(UInt64(tag.rawValue))
            write(value, to: &writer)
        }
        writer.write(UInt64(way.nodes.count))
        for node in way.nodes {
            writer.write(step: node.id)
            writer.write(step: Int64(node.latitude))
            writer.write(step: Int64(node.longitude))
        }
        return writer.bytes
    }

    static func decoded(_ reader: inout PackedReader) throws -> TrailGraphSquareFile.Way {
        let id = try reader.readStep()
        let highway = try reader.readString()
        var tags: [TrailGraphSquareFile.Tag: String] = [:]
        for _ in try 0..<reader.readCount() {
            guard let tag = TrailGraphSquareFile.Tag(rawValue: Int(try reader.readVarint())) else {
                throw PackedFileError.corrupt
            }
            tags[tag] = try reader.readString()
        }
        let nodes = try (0..<reader.readCount()).map { _ in
            TrailGraphSquareFile.Node(
                id: try reader.readStep(),
                latitude: Int32(truncatingIfNeeded: try reader.readStep()),
                longitude: Int32(truncatingIfNeeded: try reader.readStep())
            )
        }
        return TrailGraphSquareFile.Way(id: id, highway: highway, tags: tags, nodes: nodes)
    }

    private static func write(_ text: String, to writer: inout PackedWriter) {
        let bytes = Array(text.utf8)
        writer.write(UInt64(bytes.count))
        writer.bytes.append(contentsOf: bytes)
    }
}
