//
//  TrailGraph.swift
//  OpenHikes
//
//  Compact, cacheable OSM walking graph. Ways are split at every OSM node so
//  shared node identifiers naturally become routable junctions.
//

import Algorithms
import CoreLocation
import Foundation

nonisolated struct TrailGraphNode: Codable, Equatable, Hashable, Sendable {
    let id: Int64
    let latitude: Double
    let longitude: Double

    init(id: Int64, coordinate: CLLocationCoordinate2D) {
        self.id = id
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Ordered by way, then by the segment's place along it: the order a
/// ``TrailGraph`` keeps its edges in.
nonisolated struct TrailGraphEdgeID: Codable, Comparable, Hashable, Sendable {
    let wayID: Int64
    let segmentIndex: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.wayID, lhs.segmentIndex) < (rhs.wayID, rhs.segmentIndex)
    }
}

nonisolated struct TrailGraphEdge: Codable, Equatable, Hashable, Sendable {
    let id: TrailGraphEdgeID
    let fromNodeID: Int64
    let toNodeID: Int64
    let lengthMeters: Double
    let name: String?
    let hikingRouteName: String?
    let sacScale: String?
    let trailVisibility: String?
    let access: String?
    let surface: String?
    /// OSM `tracktype` (`grade1`…`grade5`), the firmness scale tracks carry
    /// instead of a `surface` tag often enough to be worth keeping.
    let tracktype: String?
    /// OSM `highway`, which is what says whether this is a trail or a road
    /// joining two — see ``TrailGraphHighway``. `nil` on edges decoded before
    /// roads were downloaded, all of which were trails.
    let highway: String?

    var displayName: String? {
        hikingRouteName ?? name
    }

    init(
        id: TrailGraphEdgeID,
        fromNodeID: Int64,
        toNodeID: Int64,
        lengthMeters: Double,
        name: String? = nil,
        hikingRouteName: String? = nil,
        sacScale: String? = nil,
        trailVisibility: String? = nil,
        access: String? = nil,
        surface: String? = nil,
        tracktype: String? = nil,
        highway: String? = nil
    ) {
        self.id = id
        self.fromNodeID = fromNodeID
        self.toNodeID = toNodeID
        self.lengthMeters = lengthMeters
        self.name = name
        self.hikingRouteName = hikingRouteName
        self.sacScale = sacScale
        self.trailVisibility = trailVisibility
        self.access = access
        self.surface = surface
        self.tracktype = tracktype
        self.highway = highway
    }

    var isTrail: Bool {
        TrailGraphHighway.isTrail(highway)
    }
}

nonisolated struct TrailGraph: Codable, Equatable, Sendable {
    let nodes: [TrailGraphNode]
    let edges: [TrailGraphEdge]

    static let empty = Self(nodes: [], edges: [])

    var isEmpty: Bool {
        nodes.isEmpty || edges.isEmpty
    }
}

nonisolated extension TrailGraph {
    /// A graph of `nodes` and `edges` in the one order every reader builds it
    /// in: nodes by id, edges by ``TrailGraphEdgeID``. A region read from a
    /// square has to be the graph Overpass gives, so that the two merge
    /// (*The trail graph* in `AGENTS.md`), and `==` on two graphs compares
    /// that order too, so the square's reader, Overpass's decoder and
    /// ``init(merging:)`` all build through here rather than each sorting its
    /// own way. It is in an extension so that the memberwise initializer
    /// stays, for a graph already in order.
    init(sorting nodes: some Sequence<TrailGraphNode>, edges: some Sequence<TrailGraphEdge>) {
        self.init(
            nodes: nodes.sorted { $0.id < $1.id },
            edges: edges.sorted { $0.id < $1.id }
        )
    }

    /// Every one of `graphs`, each node and edge once: where several hold the
    /// same id, the copy of the last that holds it, because `keyed(by:)`
    /// keeps the last value it meets.
    ///
    /// One table and one sort for them all. Merging many graphs one after
    /// another sorts everything gathered so far at every step, which over a
    /// long route's regions grows with the square of their count.
    init(merging graphs: [Self]) {
        self.init(
            sorting: graphs.lazy.flatMap(\.nodes).keyed(by: \.id).values,
            edges: graphs.lazy.flatMap(\.edges).keyed(by: \.id).values
        )
    }

    /// ``init(merging:)`` over `graphs`, or `nil` where there are none. One
    /// graph alone is handed back as it is, not sorted again: live matching
    /// reads a single region over and over.
    static func merged(_ graphs: [Self]) -> Self? {
        graphs.count > 1 ? Self(merging: graphs) : graphs.first
    }
}
