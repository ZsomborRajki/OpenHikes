//
//  PackedSquareBytesTests.swift
//  OpenHikesTests
//
//  The bytes of four kinds of square, spelled out: a round trip still passes
//  when a writer and its reader change together, and the archives on the
//  server do not change with them. ``TrailCellFileTests`` spells the day
//  hikes'.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Packed square bytes")
struct PackedSquareBytesTests {
    /// The spaces in `digits` only group them.
    private static func expect(
        _ file: some PackedFile,
        hasBody digits: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let body = file.encodedBody().map { String(format: "%02x", $0) }.joined()
        #expect(body == digits.filter(\.isHexDigit), sourceLocation: sourceLocation)
    }

    @Test("a square of hiking routes is written as the bytes the server holds")
    func hikingRoutes() {
        let square = RouteSquareFile(
            routes: [
                RouteSquareFile.Route(id: 7, tags: ["ref": "E4", "network": "iwn", "name": "E4"]),
                RouteSquareFile.Route(id: 5, tags: [:]),
            ],
            lines: [
                RouteSquareFile.Line(
                    network: .international,
                    routes: [0, 1],
                    points: [
                        RouteSquareFile.Point(latitude: 100, longitude: -1),
                        RouteSquareFile.Point(latitude: 98, longitude: 63),
                    ]
                ),
                RouteSquareFile.Line(
                    network: .local,
                    routes: [1],
                    points: [RouteSquareFile.Point(latitude: 98, longitude: 64)]
                ),
            ],
            coordinateScale: 1000
        )

        Self.expect(square, hasBody: """
        e807 05 046e616d65 024534 076e6574776f726b 0369776e 03726566 \
        02 0e 03 0001 0203 0401 03 00 \
        02 04 020001 02 c80101 038001 01 0101 01 0002
        """)
    }

    @Test("a square of places is written as the bytes the server holds")
    func places() {
        let square = PlaceSquareFile(
            places: [
                PlaceSquareFile.Place(
                    element: .way,
                    id: 3,
                    box: PlaceSquareFile.Box(south: -2, west: 10, north: 1, east: 210),
                    tags: ["name": "Hut"]
                ),
                PlaceSquareFile.Place(
                    element: .node,
                    id: 9,
                    point: PlaceSquareFile.Point(latitude: 5, longitude: -5),
                    tags: ["natural": "peak", "ele": "9"]
                ),
            ],
            coordinateScale: 1000
        )

        Self.expect(square, hasBody: """
        e807 06 03656c65 0139 076e61747572616c 047065616b 046e616d65 03487574 \
        02 00 12 0a09 0000 02 0001 0203 \
        01 0b 0d1e 03c801 01 0405
        """)
    }

    @Test("a square of the trail graph is written as the bytes the server holds")
    func trailGraph() {
        let square = TrailGraphSquareFile(
            ways: [
                TrailGraphSquareFile.Way(
                    id: 9,
                    highway: "steps",
                    tags: [:],
                    nodes: [TrailGraphSquareFile.Node(id: 2, latitude: 0, longitude: 0)]
                ),
                TrailGraphSquareFile.Way(
                    id: 4,
                    highway: "path",
                    tags: [.tracktype: "path", .name: "A"],
                    nodes: [
                        TrailGraphSquareFile.Node(id: 1, latitude: 1, longitude: 100),
                        TrailGraphSquareFile.Node(id: 300, latitude: -1, longitude: 100),
                    ]
                ),
            ],
            coordinateScale: 1000
        )

        Self.expect(square, hasBody: """
        e807 03 0470617468 0141 057374657073 \
        02 08 00 41 01 00 02 02 02c801 d604 0300 \
        0a 02 00 01 d304 02c701
        """)
    }

    @Test("a square of heights is written as the bytes the server holds")
    func heights() {
        let square = ElevationSquareFile(rows: 2, columns: 2, heights: [800, 801, 799, ElevationSquareFile.unknown])

        Self.expect(square, hasBody: "02 02 400201c0 060000f9")
    }
}
