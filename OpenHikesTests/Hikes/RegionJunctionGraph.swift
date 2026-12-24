//
//  RegionJunctionGraph.swift
//  OpenHikesTests
//
//  A trail graph kept by region, for the suites about a walk's junctions
//  read with part of the graph missing. Each region holds a graph or
//  refuses, as ground with no signal and nothing downloaded does, and the
//  suite changes either as an area comes down or goes.
//

import CoreLocation
import Foundation
@testable import OpenHikes

/// Regions by a rule the suite names, each holding a graph or refusing.
///
/// What a region it refused leaves behind is nothing: a stub that answered
/// ``cachedGraph(covering:)`` for it after a failed prefetch would hand the
/// guide the whole graph on its first read. A region it holds no graph for
/// and does not refuse is one nothing was asked for: past the network's
/// budget, where only a download is read, it is missing.
actor RegionJunctionGraph: TrailGraphProviding {
    static let south = TrailGraphRegion(zoom: 12, x: 1, y: 1)
    static let north = TrailGraphRegion(zoom: 12, x: 1, y: 0)

    private let rule: @Sendable (CLLocationCoordinate2D) -> TrailGraphRegion?
    private var graphs: [TrailGraphRegion: TrailGraph]
    private var refused: Set<TrailGraphRegion>

    init(
        rule: @escaping @Sendable (CLLocationCoordinate2D) -> TrailGraphRegion?,
        graphs: [TrailGraphRegion: TrailGraph],
        refused: Set<TrailGraphRegion> = []
    ) {
        self.rule = rule
        self.graphs = graphs
        self.refused = refused
    }

    /// Two regions split along a line of latitude, a point on it in the
    /// northern one. The southern answers, and the northern refuses until
    /// the suite says it has arrived.
    init(south: TrailGraph, north: TrailGraph, boundaryLatitude: Double) {
        let (southRegion, northRegion) = (Self.south, Self.north)
        self.init(
            rule: { $0.latitude < boundaryLatitude ? southRegion : northRegion },
            graphs: [southRegion: south, northRegion: north],
            refused: [northRegion]
        )
    }

    /// The northern region comes down.
    func arrive() { refused.remove(Self.north) }

    /// The southern region holds `graph` from now on, or, `nil`, can no
    /// longer be read at all: its offline map deleted, or its copy evicted,
    /// with no signal to fetch it again.
    func changeSouth(to graph: TrailGraph?) {
        graphs[Self.south] = graph
        if graph == nil { refused.insert(Self.south) } else { refused.remove(Self.south) }
    }

    nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        rule(coordinate)
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) throws {
        guard let region = rule(coordinate), refused.contains(region) else { return }
        throw URLError(.notConnectedToInternet)
    }

    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? {
        var merged: TrailGraph?
        for region in regions(coordinates).subtracting(refused).sorted(by: { ($0.y, $0.x) > ($1.y, $1.x) }) {
            guard let graph = graphs[region] else { continue }
            merged = merged?.merging(graph) ?? graph
        }
        return merged
    }

    func isKept(around coordinate: CLLocationCoordinate2D) -> Bool {
        guard let region = rule(coordinate) else { return false }
        return graphs[region] != nil && !refused.contains(region)
    }

    private func regions(_ coordinates: [CLLocationCoordinate2D]) -> Set<TrailGraphRegion> {
        Set(coordinates.compactMap(rule))
    }
}
