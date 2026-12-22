//
//  PlaceSquareFileTests.swift
//  OpenHikesTests
//
//  What one square of places is as bytes, and the two lists the tool that
//  writes it carries in place of the app's: which elements are places, and
//  which of their tags are kept.
//
//  The tool compiles the file this tests and cannot compile
//  ``TrailPointQuery``, so the kinds are written twice. The case below that
//  holds the two to one answer is what keeps a square from filing a kind no
//  search asks for, or leaving out one every search does.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Place square file")
struct PlaceSquareFileTests {
    private static let peak = PlaceSquareFile.Place(
        element: .node,
        id: 26_863_613,
        point: PlaceSquareFile.Point(latitude: 47_593_738, longitude: 13_067_046),
        tags: ["ele": "2522", "name": "Hoher Göll, „Gipfel“ = 100%", "natural": "peak", "wikidata": "Q694427"]
    )
    private static let hut = PlaceSquareFile.Place(
        element: .way,
        id: 31_008_412,
        box: PlaceSquareFile.Box(south: 47_562_980, west: 12_936_201, north: 47_563_102, east: 12_936_379),
        tags: ["name": "Kärlingerhaus", "tourism": "alpine_hut"]
    )
    private static let shelter = PlaceSquareFile.Place(
        element: .relation,
        id: 1234,
        box: PlaceSquareFile.Box(south: -33_900_400, west: -70_100_300, north: -33_899_600, east: -70_099_700),
        tags: ["amenity": "shelter"]
    )

    @Test("a square reads back as the places it was written with")
    func aSquareRoundTrips() throws {
        let file = PlaceSquareFile(places: [Self.peak, Self.hut, Self.shelter])

        let read = try PlaceSquareFile(decoding: file.encoded())

        #expect(read == file)
        #expect(read.places.map(\.box) == [Self.peak, Self.hut, Self.shelter].map(\.box))
    }

    /// As Overpass's `out center` has it: a node's pin is its own point, and
    /// an area's the middle of its box.
    @Test("a place's pin is the middle of its box")
    func thePinIsTheMiddle() {
        #expect(Self.peak.point == PlaceSquareFile.Point(latitude: 47_593_738, longitude: 13_067_046))
        #expect(Self.peak.box.south == Self.peak.box.north)
        #expect(Self.hut.point == PlaceSquareFile.Point(latitude: 47_563_041, longitude: 12_936_290))
        #expect(Self.shelter.point == PlaceSquareFile.Point(latitude: -33_900_000, longitude: -70_100_000))
    }

    /// A square's digest is taken over its body, so the same places have to
    /// give the same bytes however a build met them.
    @Test("the same places give the same body, in whatever order they came")
    func theBodyIsDeterministic() throws {
        let forward = PlaceSquareFile(places: [Self.peak, Self.hut, Self.shelter])
        let backward = PlaceSquareFile(places: [Self.shelter, Self.hut, Self.peak])

        let read = try PlaceSquareFile(decoding: backward.encoded())

        #expect(forward.encodedBody() == backward.encodedBody())
        #expect(read.places.map(\.id) == [Self.peak, Self.hut, Self.shelter].map(\.id), "by element, then by id")
    }

    @Test("bytes that are not a square are refused, never read as places")
    func otherBytesAreRefused() {
        let encoded = PlaceSquareFile(places: [Self.peak]).encoded()
        let offTheEarth = PlaceSquareFile(places: [
            PlaceSquareFile.Place(
                element: .node,
                id: 1,
                point: PlaceSquareFile.Point(latitude: 91_000_000, longitude: 0),
                tags: [:]
            ),
        ])
        // A corner on the Earth whose box reaches past the pole.
        let reachingOff = PlaceSquareFile(places: [
            PlaceSquareFile.Place(
                element: .way,
                id: 1,
                box: PlaceSquareFile.Box(south: 89_000_000, west: 0, north: 91_000_000, east: 1),
                tags: [:]
            ),
        ])

        #expect(throws: PackedFileError.wrongFormat) {
            try PlaceSquareFile(decoding: TrailCellFile(relations: []).encoded())
        }
        // Cut inside the envelope: a body cut short is a packed stream that
        // does not unpack, which is `corrupt`.
        #expect(throws: PackedFileError.truncated) {
            try PlaceSquareFile(decoding: encoded.prefix(5))
        }
        #expect(throws: PackedFileError.corrupt) {
            try PlaceSquareFile(decoding: offTheEarth.encoded())
        }
        #expect(throws: PackedFileError.corrupt) {
            try PlaceSquareFile(decoding: reachingOff.encoded())
        }
    }

    /// The reach is added to the corner, so one near the largest number there
    /// is would stop the app if it were added before it was checked.
    @Test("a box reaching further than any number can is refused, not a crash", arguments: [
        UInt64(Int64.max), UInt64(Int64.max) + 1, UInt64.max,
    ])
    func aReachPastTheLargestNumber(reach: UInt64) {
        for (height, width) in [(reach, 0), (0, reach)] {
            var body = PackedWriter()
            // One degree to the unit, no strings, and one way, whose corner is
            // a step north and a step east.
            for value in [1, 0, 1, 1, 0, 2, 2, height, width, 0] { body.write(value) }
            let file = PackedEnvelope.file(
                magic: Array("OHPS".utf8),
                version: PlaceSquareFile.formatVersion,
                body: Data(body.bytes)
            )

            #expect(throws: PackedFileError.corrupt) { try PlaceSquareFile(decoding: file) }
        }
    }

    /// Version 1 put a pin where version 2 puts a box, so its bytes would
    /// read as other places entirely. The squares uploaded before the box
    /// are refused instead, and a search asks Overpass.
    @Test("a square of the first version, which kept no box, is refused")
    func theFirstVersionIsRefused() {
        let firstVersion = PackedEnvelope.file(
            magic: Array("OHPS".utf8),
            version: 1,
            body: PlaceSquareFile(places: [Self.peak]).encodedBody()
        )

        #expect(throws: PackedFileError.unsupportedVersion(1)) {
            try PlaceSquareFile(decoding: firstVersion)
        }
    }

    @Test("the tool files exactly the kinds a place search asks for")
    func theKindsAreTheQuerysKinds() {
        let asked = TrailPointQuery.kinds.map { kind in
            PlaceSquareFile.Kind(key: kind.key, value: kind.value, includesAreas: kind.includesAreas)
        }

        #expect(PlaceSquareFile.kinds == asked)
    }

    @Test("a square keeps every tag a place, its symbol and its card are read from")
    func theKeptTagsAreEveryTagRead() {
        let read = Set(TrailPlaceFact.Kind.allCases.flatMap(\.tagKeys))
            .union(TrailPointQuery.kinds.map(\.key))
            .union(["name", "wikidata"])

        #expect(PlaceSquareFile.keptTagKeys == read)
    }

    /// The shape of ``TrailPointQuery/query(in:symbols:)``: every kind as a
    /// node, and only some as ways and relations.
    @Test("a node of any kind is a place, and a way or a relation only of a kind mapped as an area")
    func whatIsAPlace() {
        #expect(PlaceSquareFile.isPlace(.node, tags: ["amenity": "parking"]))
        #expect(!PlaceSquareFile.isPlace(.way, tags: ["amenity": "parking"]))
        #expect(PlaceSquareFile.isPlace(.way, tags: ["tourism": "alpine_hut"]))
        #expect(PlaceSquareFile.isPlace(.relation, tags: ["amenity": "shelter", "building": "yes"]))
        #expect(!PlaceSquareFile.isPlace(.node, tags: ["tourism": "information"]))
    }
}
