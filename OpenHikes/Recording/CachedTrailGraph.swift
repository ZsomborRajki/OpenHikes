//
//  CachedTrailGraph.swift
//  OpenHikes
//
//  One region of the trail graph as the file ``OverpassTrailGraphProvider``
//  keeps of it. Not ``TrailGraphSquareFile``, which has no place for a segment
//  an Overpass answer leaves out of the middle of a way.
//
//  The body, inside a ``PackedEnvelope`` marked `OHGC`, is unsigned LEB128
//  integers throughout:
//
//      fetched, format, arrived       dates as the bits of their seconds
//      count, then each string        every tag value, once
//      count, then each node          its id and its point, each as the step
//                                     from the node before
//      count of edges
//      count, then each run of edges of one way with the same tags:
//          way                        as the step from the run before
//          tags                       a bit for each, then its string's index
//          count, then each edge:
//              segment                as the step from the one due next
//              from, to               each a node's index, as the step from
//                                     the one before it

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

nonisolated struct CachedTrailGraph: Decodable, Equatable, Sendable {
    let fetchedAt: Date
    let graph: TrailGraph
    /// What the region holds, as ``OverpassTrailGraphProvider/cacheFormat``
    /// counts it. `nil` in every file written before formats were counted.
    var format: Int?
    /// When the download that held the region as it was asked for came onto
    /// the device: `nil` where none did, and in files from before this was
    /// kept. The copy's age against a download is told by it.
    var downloadArrival: Date?
}

nonisolated extension CachedTrailGraph {
    static let magic: [UInt8] = Array("OHGC".utf8)
    /// How a file is packed, where ``format`` is what it holds. A file packed
    /// another way is refused, and so fetched again.
    static let formatVersion: UInt8 = 1
    /// OpenStreetMap's own precision. Both sources' positions come back as the
    /// very same `Double`s, and an edge's length is worked out from them again
    /// as each source worked it out.
    private static let coordinateScale: Int32 = 10_000_000
    /// The largest JSON file still read, some 140,000 edges: twice the region
    /// of Innsbruck. Decoding one takes five to seven times its size in memory,
    /// so a metropolis's is refused and the region fetched again.
    static let maximumJSONBytes = 32_000_000
}

// MARK: - Writing

nonisolated extension CachedTrailGraph {
    /// Refuses a graph with an edge whose node it lacks, or a node off the
    /// Earth, which neither source makes.
    func encoded() throws -> Data {
        var strings = PackedStringTable()
        var runs = PackedWriter()
        let count = try Self.write(graph, to: &runs, strings: &strings)

        var body = PackedWriter()
        body.write(fetchedAt.timeIntervalSinceReferenceDate.bitPattern)
        body.write(UInt64(format ?? 0))
        body.write(downloadArrival == nil ? 0 : 1)
        if let downloadArrival { body.write(downloadArrival.timeIntervalSinceReferenceDate.bitPattern) }
        body.write(strings: strings)
        try Self.write(graph.nodes, to: &body)
        body.write(UInt64(graph.edges.count))
        body.write(count: count, of: runs)
        return PackedEnvelope.file(magic: Self.magic, version: Self.formatVersion, body: Data(body.bytes))
    }

    private static func write(_ nodes: [TrailGraphNode], to body: inout PackedWriter) throws {
        var position = PackedPosition(unitsPerDegree: coordinateScale)
        var previous: Int64 = 0
        body.write(UInt64(nodes.count))
        for node in nodes {
            guard let latitude = Int32(exactly: (node.latitude * Double(coordinateScale)).rounded()),
                  let longitude = Int32(exactly: (node.longitude * Double(coordinateScale)).rounded())
            else { throw PackedFileError.corrupt }
            body.write(step: node.id &- previous)
            previous = node.id
            position.write(latitude: latitude, longitude: longitude, to: &body)
        }
    }

    /// Answers how many runs it wrote.
    private static func write(
        _ graph: TrailGraph,
        to runs: inout PackedWriter,
        strings: inout PackedStringTable
    ) throws -> Int {
        let places = Dictionary(
            graph.nodes.enumerated().map { ($0.element.id, Int64($0.offset)) },
            uniquingKeysWith: { first, _ in first }
        )
        var count = 0
        var way: Int64 = 0
        var end: Int64 = 0
        for run in graph.edges.chunked(by: { $0.id.wayID == $1.id.wayID && $0.packedTags == $1.packedTags }) {
            guard let first = run.first else { continue }
            count += 1
            runs.write(step: first.id.wayID &- way)
            way = first.id.wayID
            let tags = first.packedTags
            runs.write(tags.indexed().reduce(UInt64(0)) { $1.element == nil ? $0 : $0 | 1 << UInt64($1.index) })
            for tag in tags.compactMap(\.self) { runs.write(strings.index(of: tag)) }
            runs.write(UInt64(run.count))
            var due = 0
            for edge in run {
                guard let from = places[edge.fromNodeID], let to = places[edge.toNodeID] else {
                    throw PackedFileError.corrupt
                }
                runs.write(step: Int64(edge.id.segmentIndex - due))
                due = edge.id.segmentIndex + 1
                runs.write(step: from - end)
                runs.write(step: to - from)
                end = to
            }
        }
        return count
    }
}

// MARK: - Reading

nonisolated extension CachedTrailGraph {
    /// Reads a file ``encoded()`` wrote, or the JSON that builds up to 1.8.1
    /// filed the same region as. Reading that keeps ground a phone already has
    /// from being asked for again; it can go once a release that packs its
    /// files has been out for longer than ``OverpassCache/lifetime``.
    init(decoding file: Data) throws {
        guard Self.isPacked(file) else {
            guard file.count <= Self.maximumJSONBytes else { throw PackedFileError.wrongFormat }
            self = try JSONDecoder().decode(Self.self, from: file)
            return
        }
        var reader = PackedReader(
            bytes: try PackedEnvelope.body(of: file, magic: Self.magic, version: Self.formatVersion)
        )
        fetchedAt = try reader.readDate()
        guard let format = Int(exactly: try reader.readVarint()) else { throw PackedFileError.corrupt }
        self.format = format
        downloadArrival = try reader.readVarint() == 0 ? nil : reader.readDate()
        let strings = try reader.readStrings()
        let nodes = try reader.readNodes(scale: Self.coordinateScale)
        graph = TrailGraph(nodes: nodes, edges: try reader.readEdges(between: nodes, strings: strings))
        guard reader.isAtEnd else { throw PackedFileError.corrupt }
    }
}

nonisolated extension CachedTrailGraph {
    static func isPacked(_ file: Data) -> Bool {
        file.starts(with: magic)
    }
}

nonisolated private extension PackedReader {
    mutating func readDate() throws -> Date {
        Date(timeIntervalSinceReferenceDate: Double(bitPattern: try readVarint()))
    }

    mutating func readNodes(scale: Int32) throws -> [TrailGraphNode] {
        var position = PackedPosition(unitsPerDegree: scale)
        var id: Int64 = 0
        return try (0..<readCount()).map { _ in
            id &+= try readStep()
            let point = try position.step(&self)
            return TrailGraphNode(id: id, coordinate: CLLocationCoordinate2D(
                latitude: Double(point.latitude) / Double(scale),
                longitude: Double(point.longitude) / Double(scale)
            ))
        }
    }

    mutating func readEdges(between nodes: [TrailGraphNode], strings: [String]) throws -> [TrailGraphEdge] {
        var edges: [TrailGraphEdge] = []
        edges.reserveCapacity(try readCount())
        var way: Int64 = 0
        var end: Int64 = 0
        for _ in try 0..<readCount() {
            way &+= try readStep()
            let present = try readVarint()
            guard present >> UInt64(TrailGraphEdge.packedTagCount) == 0 else { throw PackedFileError.corrupt }
            let tags = try (0..<TrailGraphEdge.packedTagCount).map { bit in
                present & (1 << UInt64(bit)) == 0 ? nil : try readIndexedString(strings)
            }
            var due: Int64 = 0
            for _ in try 0..<readCount() {
                let segment = due &+ (try readStep())
                due = segment &+ 1
                let from = end &+ (try readStep())
                end = from &+ (try readStep())
                let places = Int64(nodes.startIndex)..<Int64(nodes.endIndex)
                guard places.contains(from), places.contains(end), (0...Int64(Int32.max)).contains(segment)
                else { throw PackedFileError.corrupt }
                edges.append(TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: way, segmentIndex: Int(segment)),
                    from: nodes[Int(from)],
                    to: nodes[Int(end)],
                    packedTags: tags
                ))
            }
        }
        return edges
    }
}

nonisolated private extension TrailGraphEdge {
    static let packedTagCount = 8

    /// The tags, in the order their bits are numbered.
    var packedTags: [String?] {
        [name, hikingRouteName, sacScale, trailVisibility, access, surface, tracktype, highway]
    }

    init(id: TrailGraphEdgeID, from: TrailGraphNode, to: TrailGraphNode, packedTags: [String?]) {
        self.init(
            id: id,
            fromNodeID: from.id,
            toNodeID: to.id,
            lengthMeters: RouteGeometry.distanceMeters(from: from.coordinate, to: to.coordinate),
            name: packedTags[0],
            hikingRouteName: packedTags[1],
            sacScale: packedTags[2],
            trailVisibility: packedTags[3],
            access: packedTags[4],
            surface: packedTags[5],
            tracktype: packedTags[6],
            highway: packedTags[7]
        )
    }
}
