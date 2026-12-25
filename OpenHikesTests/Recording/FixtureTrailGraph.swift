//
//  FixtureTrailGraph.swift
//  OpenHikesTests
//
//  The trail graph a suite draws by hand: points, and the ways through them.
//  Each segment is as long as the ground between its ends. A graph whose
//  lengths are not, or whose edges are the point of the test, is built from
//  its edges instead.
//

import CoreLocation
@testable import OpenHikes
import OpenHikesData
import Testing

// swiftlint:disable no_magic_numbers

/// A way of a hand-drawn graph: the points it runs through, by id.
nonisolated struct FixtureWay {
    let id: Int64
    let through: [Int64]
    var name: String?
    var highway: String?
    var surface: String?
    var tracktype: String?
    var sacScale: String?
    /// The number of its first segment, for a way whose other part is in
    /// another region's graph.
    var firstSegment = 0
}

nonisolated extension TrailGraphNode {
    /// A node at each of `places`, numbered in order from `first`.
    static func numbered(_ places: [CLLocationCoordinate2D], from first: Int64 = 1) -> [Self] {
        places.enumerated().map { offset, place in
            Self(id: first + Int64(offset), coordinate: place)
        }
    }
}

nonisolated extension TrailGraph {
    /// Both graphs, each node and edge once: where the two hold the same id,
    /// `other`'s copy.
    func merging(_ other: Self) -> Self {
        Self(merging: [self, other])
    }

    /// Two ways of much the same length round a loop, "North Fork" and "South
    /// Fork", with "Fork Trail" leading to it and on from it.
    static let fork = Self(
        points: [
            1: (47.6300, 12.8600), // start
            2: (47.6302, 12.8600), // west junction
            3: (47.6340, 12.8600),
            4: (47.6340, 12.8640),
            5: (47.6302, 12.8640), // east junction
            6: (47.6300, 12.8640), // finish
            7: (47.6260, 12.8600),
            8: (47.6260, 12.8640),
        ],
        ways: [
            FixtureWay(id: 10, through: [1, 2], name: "Fork Trail"),
            FixtureWay(id: 11, through: [2, 3, 4, 5], name: "North Fork"),
            FixtureWay(id: 12, through: [2, 7, 8, 5], name: "South Fork"),
            FixtureWay(id: 13, through: [5, 6], name: "Fork Trail"),
        ]
    )

    /// Each point's id with its latitude and longitude, and the ways through
    /// them.
    init(points: KeyValuePairs<Int64, (Double, Double)>, ways: [FixtureWay]) {
        self.init(
            nodes: points.map { id, place in
                TrailGraphNode(id: id, coordinate: CLLocationCoordinate2D(latitude: place.0, longitude: place.1))
            },
            ways: ways
        )
    }

    /// `ways` through `nodes`. A way through a point that is not one of them
    /// is recorded as an issue: the graph would have a hole in it.
    init(nodes: [TrailGraphNode], ways: [FixtureWay]) {
        let places = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.coordinate) })
        let edges = ways.flatMap { way in
            zip(way.through, way.through.dropFirst()).enumerated().compactMap { offset, ends -> TrailGraphEdge? in
                guard let from = places[ends.0], let to = places[ends.1] else {
                    Issue.record("way \(way.id) runs through a point the graph does not have")
                    return nil
                }
                return TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: way.id, segmentIndex: way.firstSegment + offset),
                    fromNodeID: ends.0,
                    toNodeID: ends.1,
                    lengthMeters: RouteGeometry.distanceMeters(from: from, to: to),
                    name: way.name,
                    sacScale: way.sacScale,
                    surface: way.surface,
                    tracktype: way.tracktype,
                    highway: way.highway
                )
            }
        }
        self.init(nodes: nodes, edges: edges)
    }
}

// swiftlint:enable no_magic_numbers
