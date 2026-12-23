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

nonisolated struct RouteSquareFile: Equatable, PackedFile, Sendable {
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

    static let magic: [UInt8] = Array("OHRS".utf8)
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
}

// MARK: - Writing

nonisolated extension RouteSquareFile {
    func encodedBody() -> Data {
        var strings = PackedStringTable()
        var table = PackedWriter()
        var previousID: Int64 = 0
        for route in routes {
            table.write(step: route.id &- previousID)
            previousID = route.id
            table.write(tags: route.tags, strings: &strings)
        }

        var drawn = PackedWriter()
        var position = PackedPosition(unitsPerDegree: coordinateScale)
        for line in lines {
            drawn.write(UInt64(line.network.rawValue))
            drawn.write(UInt64(line.routes.count))
            for route in line.routes {
                drawn.write(UInt64(route))
            }
            drawn.write(UInt64(line.points.count))
            for point in line.points {
                position.write(latitude: point.latitude, longitude: point.longitude, to: &drawn)
            }
        }

        var body = PackedWriter()
        body.write(scale: coordinateScale, strings: strings)
        body.write(count: routes.count, of: table)
        body.write(count: lines.count, of: drawn)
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
