//
//  CachedTrailGraphTests.swift
//  OpenHikesTests
//
//  A region's file gives back the very graph that was filed, whichever source
//  it came from, and stays small for a city's.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing

@Suite("Cached trail graph file")
struct CachedTrailGraphTests {
    private static let fetched = Date(timeIntervalSinceReferenceDate: 800_000_000.1)
    private static let arrived = Date(timeIntervalSinceReferenceDate: 799_999_999.7)

    /// Two ways that share node 3, at Overpass's seven decimals. Way 10 has a
    /// node the answer leaves out (99) and one written twice, so its edges
    /// have gaps in their numbers, and way 11 is a road the other way round.
    private static let gappedAnswer = """
    {"elements": [
        {"type":"node","id":1,"lat":47.6300001,"lon":12.8600007},
        {"type":"node","id":2,"lat":47.6310003,"lon":12.8600009},
        {"type":"node","id":3,"lat":47.6320011,"lon":12.8612345},
        {"type":"node","id":4,"lat":47.6333333,"lon":12.8623457},
        {"type":"node","id":12345678901,"lat":-33.8999999,"lon":-70.1000001},
        {"type":"way","id":10,"nodes":[1,2,99,3,3,4],"tags":{
            "highway":"path","name":"Höhenweg","sac_scale":"mountain_hiking","trail_visibility":"good",
            "access":"yes","surface":"gravel","tracktype":"grade2"}},
        {"type":"way","id":11,"nodes":[12345678901,3,1],"tags":{"highway":"residential"}},
        {"type":"relation","id":100,"members":[{"type":"way","ref":10,"role":""}],
            "tags":{"route":"hiking","name":"Alpine Route"}}
    ]}
    """

    private static func file(of graph: TrailGraph, arrival: Date? = nil) -> CachedTrailGraph {
        CachedTrailGraph(
            fetchedAt: fetched,
            graph: graph,
            format: OverpassTrailGraphProvider.cacheFormat,
            downloadArrival: arrival
        )
    }

    /// A way of five edges somewhere in the region, no two alike.
    private static func way(_ number: Int) -> TrailGraphSquareFile.Way {
        let latitude = 47_630_000 + number * 7919 % 60_000
        let longitude = 12_860_000 + number * 6007 % 80_000
        let nodes = (0..<6).map { step in
            TrailGraphSquareFile.Node(
                id: Int64(number * 100 + step * 7),
                latitude: Int32(latitude + step * 131),
                longitude: Int32(longitude + step * 173)
            )
        }
        return TrailGraphSquareFile.Way(
            id: Int64(number) * 97,
            highway: "path",
            tags: [.name: "Weg \(number / 3)", .surface: "gravel"],
            nodes: nodes
        )
    }

    /// `==` compares every position and length to the last bit.
    @Test("a region from Overpass is read back as it was filed, and filed again as the same bytes")
    func overpassRegionRoundTrips() throws {
        let graph = try OverpassTrailGraphProvider.decodeGraph(from: Data(Self.gappedAnswer.utf8))
        try #require(graph.edges.map(\.id.segmentIndex) == [0, 4, 0, 1], "precondition: a way with gaps")
        let filed = Self.file(of: graph, arrival: Self.arrived)

        let bytes = try filed.encoded()
        let read = try CachedTrailGraph(decoding: bytes)

        #expect(read == filed)
        #expect(try read.encoded() == bytes)
    }

    /// A square keeps a segment with no length, and holds a coarser position.
    @Test("a region from a square is read back as it was filed")
    func squareRegionRoundTrips() throws {
        var path = TrailGraphSquareFileTests.path
        path.nodes.append(TrailGraphSquareFile.Node(id: 3, latitude: 47_631_000, longitude: 12_860_000))
        path.nodes.append(TrailGraphSquareFile.Node(id: 4, latitude: 47_633_337, longitude: 12_861_113))
        let graph = TrailGraphSquareLibrary.graph(
            of: TrailGraphSquareFile(ways: [path]),
            crossing: GridBox(south: 47, west: 12, north: 48, east: 13)
        )
        try #require(graph.edges.map(\.lengthMeters).contains(0), "precondition: a segment with no length")
        let filed = Self.file(of: graph)

        #expect(try CachedTrailGraph(decoding: filed.encoded()) == filed)
    }

    @Test("a region with nothing mapped in it is read back as one")
    func emptyRegionRoundTrips() throws {
        let filed = Self.file(of: .empty)

        #expect(try CachedTrailGraph(decoding: filed.encoded()) == filed)
    }

    /// As JSON an edge took some 270 bytes, and decoding it several times that.
    @Test("an edge takes a few bytes of the file")
    func fileIsSmall() throws {
        let ways = (0..<4000).map(Self.way)
        let graph = TrailGraphSquareLibrary.graph(
            of: TrailGraphSquareFile(ways: ways),
            crossing: GridBox(south: 47, west: 12, north: 48, east: 13)
        )
        try #require(graph.edges.count == 20_000)
        let filed = Self.file(of: graph)

        let bytes = try filed.encoded()

        #expect(bytes.count < graph.edges.count * 20)
        #expect(try CachedTrailGraph(decoding: bytes) == filed)
    }

    @Test("bytes that are not a whole file of this packing are refused")
    func otherBytesAreRefused() throws {
        let bytes = try Self.file(
            of: OverpassTrailGraphProvider.decodeGraph(from: Data(Self.gappedAnswer.utf8))
        )
        .encoded()
        var nextVersion = bytes
        nextVersion[CachedTrailGraph.magic.count] = CachedTrailGraph.formatVersion + 1

        #expect(throws: PackedFileError.unsupportedVersion(CachedTrailGraph.formatVersion + 1)) {
            try CachedTrailGraph(decoding: nextVersion)
        }
        for length in 0..<bytes.count {
            #expect(throws: (any Error).self) { try CachedTrailGraph(decoding: bytes.prefix(length)) }
        }
        #expect(throws: (any Error).self) { try CachedTrailGraph(decoding: Data("not a region".utf8)) }
    }

    /// The envelope has no checksum, so a changed number can read as another
    /// graph. It must never trap, here or as the graph is filed again.
    @Test("a number out of place in a file never traps its reader")
    func damagedNumbersNeverTrap() throws {
        let file = try Self.file(of: OverpassTrailGraphProvider.decodeGraph(from: Data(Self.gappedAnswer.utf8)))
        let body = try PackedEnvelope.body(
            of: file.encoded(),
            magic: CachedTrailGraph.magic,
            version: CachedTrailGraph.formatVersion
        )
        for place in body.indices {
            for number: UInt64 in [.max, .max - 1, 1 << 63, 1 << 32, 1000] {
                var damaged = body
                damaged.replaceSubrange(place...place, with: PackedVarint.bytes(of: number))
                let bytes = PackedEnvelope.file(
                    magic: CachedTrailGraph.magic,
                    version: CachedTrailGraph.formatVersion,
                    body: Data(damaged)
                )
                guard let read = try? CachedTrailGraph(decoding: bytes) else { continue }
                _ = try? read.encoded()
            }
        }
    }

    @Test("names with an emoji, a null or nothing in them, and ground at the date line, are read back")
    func oddNamesAndGroundRoundTrip() throws {
        let answer = """
        {"elements": [
            {"type":"node","id":1,"lat":85.0511287,"lon":179.9999999},
            {"type":"node","id":2,"lat":85.0511286,"lon":-180},
            {"type":"node","id":3,"lat":-85.0511287,"lon":180},
            {"type":"way","id":1,"nodes":[1,2],"tags":{"highway":"path","name":"🥾👨‍👩‍👧 Weg"}},
            {"type":"way","id":2,"nodes":[2,3],"tags":{"highway":"path","name":"a\\u0000b"}},
            {"type":"way","id":3,"nodes":[3,1],"tags":{"highway":"path","name":""}}
        ]}
        """
        let graph = try OverpassTrailGraphProvider.decodeGraph(from: Data(answer.utf8))
        try #require(graph.edges.map(\.name) == ["🥾👨‍👩‍👧 Weg", "a\0b", ""])
        let filed = Self.file(of: graph)

        #expect(try CachedTrailGraph(decoding: filed.encoded()) == filed)
    }

    @Test("an edge whose node the graph lacks is refused, never filed as another")
    func edgeWithoutItsNodeIsRefused() {
        let node = TrailGraphNode(id: 1, coordinate: CLLocationCoordinate2D(latitude: 47, longitude: 12))
        let edge = TrailGraphEdge(
            id: TrailGraphEdgeID(wayID: 1, segmentIndex: 0),
            fromNodeID: 1,
            toNodeID: 2,
            lengthMeters: 1
        )

        #expect(throws: PackedFileError.corrupt) {
            try Self.file(of: TrailGraph(nodes: [node], edges: [edge])).encoded()
        }
    }
}
