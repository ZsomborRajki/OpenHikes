//
//  TrailCellFile.swift
//  OpenHikes
//
//  One square of OpenStreetMap's hiking routes, as the bytes its tile holds.
//  ``TrailCellGrid`` says which square.
//
//  It holds the relations as OpenStreetMap has them, **not assembled lines**: id,
//  tags, and the member ways in order, each with its role and points. Which ways
//  are the route and how they join stays ``CuratedTrailDecoding``'s, so a change to
//  those rules is a change to the app and not a rebuild of the world. A relation's
//  box is not stored either: it is the extent of its points.
//
//  After the ``PackedEnvelope`` (`OHTC`), unsigned LEB128 integers throughout:
//
//      scale                          coordinate units in one degree
//      count, then each string        every role, tag key and tag value, once
//      count, then each relation:
//        id                           as the step from the relation before
//        count, then each tag         two indices into the strings
//        count, then each way:
//          role                       an index into the strings
//          count, then each point     as the step from the point before it
//
//  Steps are zigzag-encoded, and a point steps from the last point *written*,
//  across ways and relations. Imports Foundation alone, because the tool compiles
//  it too (see ``TrailCellGrid``).
//

import Foundation

/// The routes filed under one square of ``TrailCellGrid``.
nonisolated struct TrailCellFile: Equatable, PackedFile, Sendable {
    /// One vertex of a way, in ``coordinateScale`` units.
    nonisolated struct Point: Hashable, Sendable {
        var latitude: Int32
        var longitude: Int32
    }

    /// One member way of a relation.
    nonisolated struct Way: Equatable, Sendable {
        /// The member's role, exactly as OpenStreetMap has it.
        var role: String
        var points: [Point]
    }

    /// One `route=hiking` relation.
    nonisolated struct Relation: Equatable, Sendable {
        var id: Int64
        var tags: [String: String]
        /// The member ways, in member order. Members that are nodes or other
        /// relations are not carried.
        var ways: [Way]
    }

    /// The only version this build reads or writes. See
    /// ``TrailCellGrid/generation`` for where another would go.
    static let formatVersion: UInt8 = 1

    /// The scale the tool writes: millionths of a degree, about 11 cm.
    /// OpenStreetMap's seventh digit was a quarter of every square's size, and
    /// ways that share a node still share the rounded number.
    static let standardCoordinateScale: Int32 = 1_000_000

    /// How many coordinate units make one degree.
    var coordinateScale: Int32
    var relations: [Relation]

    init(relations: [Relation], coordinateScale: Int32 = Self.standardCoordinateScale) {
        self.relations = relations
        self.coordinateScale = coordinateScale
    }
}

// MARK: - Writing

nonisolated extension TrailCellFile {
    func encodedBody() -> Data {
        var strings = PackedStringTable()
        var routes = PackedWriter()
        var previousID: Int64 = 0
        var position = PackedPosition(unitsPerDegree: coordinateScale)
        for relation in relations {
            routes.write(step: relation.id &- previousID)
            previousID = relation.id
            routes.write(tags: relation.tags, strings: &strings)
            routes.write(UInt64(relation.ways.count))
            for way in relation.ways {
                routes.write(strings.index(of: way.role))
                routes.write(UInt64(way.points.count))
                for point in way.points {
                    position.write(latitude: point.latitude, longitude: point.longitude, to: &routes)
                }
            }
        }

        var body = PackedWriter()
        body.write(scale: coordinateScale, strings: strings)
        body.write(count: relations.count, of: routes)
        return Data(body.bytes)
    }
}

// MARK: - Reading

nonisolated extension TrailCellFile {
    /// Reads a file ``encoded()`` wrote. Everything is checked: a count against
    /// the bytes left, an index against the strings, a coordinate against the
    /// Earth. Bytes that are not a square have to be an error, never a route
    /// across an ocean.
    init(decoding file: Data) throws {
        var reader = PackedReader(
            bytes: try PackedEnvelope.body(of: file, magic: Self.magic, version: Self.formatVersion)
        )
        let (scale, strings) = try reader.readScaleAndStrings()
        var relations: [Relation] = []
        var relationID: Int64 = 0
        var position = PackedPosition(unitsPerDegree: scale)
        for _ in try 0..<reader.readCount() {
            relations.append(try reader.readRelation(id: &relationID, position: &position, strings: strings))
        }
        guard reader.isAtEnd else { throw PackedFileError.corrupt }
        self.init(relations: relations, coordinateScale: scale)
    }

    static let magic: [UInt8] = Array("OHTC".utf8)
}

nonisolated private extension PackedReader {
    /// The next relation, which steps from the `id` and the `position` the one
    /// before it left.
    mutating func readRelation(
        id: inout Int64,
        position: inout PackedPosition,
        strings: [String]
    ) throws -> TrailCellFile.Relation {
        id &+= try readStep()
        let tags = try readTags(strings)
        var ways: [TrailCellFile.Way] = []
        for _ in try 0..<readCount() {
            let role = try readIndexedString(strings)
            let points = try (0..<readCount()).map { _ in
                let point = try position.step(&self)
                return TrailCellFile.Point(latitude: point.latitude, longitude: point.longitude)
            }
            ways.append(TrailCellFile.Way(role: role, points: points))
        }
        return TrailCellFile.Relation(id: id, tags: tags, ways: ways)
    }
}
