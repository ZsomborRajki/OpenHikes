//
//  RouteSquareFile.swift
//  OpenHikes
//
//  One square of the hiking-routes layer, as the bytes its tile of the archive
//  carries (``RouteSquareGrid`` says which): the ways of OpenStreetMap's hiking
//  routes cut to the square, each **once**, with its routes and the most
//  important network among them.
//
//  `OHRS` in the envelope ``PackedEnvelope`` writes, and then:
//
//      scale                          coordinate units in one degree
//      count, then each string        every tag key and value, once
//      count, then each route:
//          id                         as the step from the route before
//          count, then each tag       two indices into the strings
//      count, then each line:
//          network                    a ``RouteNetwork``
//          count, then each route     an index into the routes
//          count, then each point     as the step from the point before it
//
//  A point steps from the last point *written*, across lines. Compiled by
//  `Scripts/trail-cells.sh` too.
//

import Foundation

nonisolated struct RouteSquareFile: Equatable, Sendable {
    /// One vertex, in ``coordinateScale`` units.
    nonisolated struct Point: Hashable, Sendable {
        var latitude: Int32
        var longitude: Int32
    }

    nonisolated struct Route: Equatable, Sendable {
        var id: Int64
        var tags: [String: String]
    }

    nonisolated struct Line: Equatable, Sendable {
        var network: RouteNetwork
        /// Indices into the file's ``RouteSquareFile/routes``.
        var routes: [Int]
        var points: [Point]
    }

    /// The only version this build reads or writes.
    static let formatVersion: UInt8 = 1

    // swiftlint:disable american_spelling_in_copy
    // periphery:ignore - read by the tool behind `Scripts/trail-cells.sh`,
    // which compiles this file, when it files a route.
    /// The tags a route keeps in a square: what a label, a waymark or the
    /// colour of a line would be drawn from, `colour` spelled as
    /// OpenStreetMap's key.
    static let keptTags: Set<String> = ["colour", "name", "network", "osmc:symbol", "ref"]
    // swiftlint:enable american_spelling_in_copy

    var coordinateScale: Int32
    var routes: [Route]
    var lines: [Line]

    init(routes: [Route], lines: [Line], coordinateScale: Int32) {
        self.routes = routes
        self.lines = lines
        self.coordinateScale = coordinateScale
    }

    private static let magic: [UInt8] = Array("OHRS".utf8)
}

// MARK: - Writing

nonisolated extension RouteSquareFile {
    /// The envelope and the body, packed when that makes it smaller.
    func encoded() -> Data {
        PackedEnvelope.file(magic: Self.magic, version: Self.formatVersion, body: encodedBody())
    }

    /// The body alone, unpacked: what a square's digest is taken over, for the
    /// reason ``TrailCellFile/encodedBody()`` gives.
    func encodedBody() -> Data {
        var strings = PackedStringTable()
        var table = PackedWriter()
        var previousID: Int64 = 0
        for route in routes {
            table.write(step: route.id &- previousID)
            previousID = route.id
            let tags = route.tags.sorted { $0.key < $1.key }
            table.write(UInt64(tags.count))
            for (key, value) in tags {
                table.write(strings.index(of: key))
                table.write(strings.index(of: value))
            }
        }

        var drawn = PackedWriter()
        var previous = Point(latitude: 0, longitude: 0)
        for line in lines {
            drawn.write(UInt64(line.network.rawValue))
            drawn.write(UInt64(line.routes.count))
            for route in line.routes {
                drawn.write(UInt64(route))
            }
            drawn.write(UInt64(line.points.count))
            for point in line.points {
                drawn.write(step: Int64(point.latitude) - Int64(previous.latitude))
                drawn.write(step: Int64(point.longitude) - Int64(previous.longitude))
                previous = point
            }
        }

        var body = PackedWriter()
        body.write(UInt64(coordinateScale))
        body.write(strings: strings)
        body.write(UInt64(routes.count))
        body.bytes.append(contentsOf: table.bytes)
        body.write(UInt64(lines.count))
        body.bytes.append(contentsOf: drawn.bytes)
        return Data(body.bytes)
    }
}

// MARK: - Reading

nonisolated extension RouteSquareFile {
    /// Reads a file ``encoded()`` wrote, checking everything on the way in for
    /// the reason ``TrailCellFile/init(decoding:)`` gives.
    init(decoding file: Data) throws {
        var reader = PackedReader(
            bytes: try PackedEnvelope.body(of: file, magic: Self.magic, version: Self.formatVersion)
        )
        let (scale, strings) = try reader.readScaleAndStrings()

        var routes: [Route] = []
        var routeID: Int64 = 0
        for _ in try 0..<reader.readCount() {
            routeID &+= try reader.readStep()
            routes.append(Route(id: routeID, tags: try reader.readTags(strings)))
        }

        var lines: [Line] = []
        var position = PackedPosition(unitsPerDegree: scale)
        for _ in try 0..<reader.readCount() {
            guard let network = RouteNetwork(rawValue: UInt8(clamping: try reader.readVarint())) else {
                throw PackedFileError.corrupt
            }
            let indices = try (0..<reader.readCount()).map { _ in
                let index = try reader.readVarint()
                guard index < UInt64(routes.count) else { throw PackedFileError.corrupt }
                return Int(index)
            }
            let points = try (0..<reader.readCount()).map { _ in
                let point = try position.step(&reader)
                return Point(latitude: point.latitude, longitude: point.longitude)
            }
            lines.append(Line(network: network, routes: indices, points: points))
        }
        guard reader.isAtEnd else { throw PackedFileError.corrupt }
        self.init(routes: routes, lines: lines, coordinateScale: scale)
    }
}
