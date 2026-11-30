//
//  TrailMatcherGraphProjectionTests.swift
//  OpenHikesTests
//
//  ``TrailMatcherGraphIndex/forEachProjection(of:within:_:)`` and
//  ``TrailMatcherGraphIndex/endpoints(ofEdge:atOffset:weighted:)``, which the
//  recorder's candidates, the trail maker's snapping and a breakdown's nearest
//  way are all built on.
//
//  The graph is an L of two edges: a path running east from node 1 to node 2,
//  then a residential street running north from node 2 to node 3, indexed as
//  a walking network so the street carries its higher weight.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail graph projection")
struct TrailMatcherGraphProjectionTests {
    private static let corner = CLLocationCoordinate2D(latitude: 47.6300, longitude: 12.8620)
    private static let west = CLLocationCoordinate2D(latitude: 47.6300, longitude: 12.8600)
    private static let north = CLLocationCoordinate2D(latitude: 47.6320, longitude: 12.8620)

    private func index() -> TrailMatcherGraphIndex {
        let nodes = [
            TrailGraphNode(id: 1, coordinate: Self.west),
            TrailGraphNode(id: 2, coordinate: Self.corner),
            TrailGraphNode(id: 3, coordinate: Self.north),
        ]
        let edges = [
            TrailGraphEdge(
                id: TrailGraphEdgeID(wayID: 10, segmentIndex: 0),
                fromNodeID: 1,
                toNodeID: 2,
                lengthMeters: RouteGeometry.distanceMeters(from: Self.west, to: Self.corner),
                highway: "path"
            ),
            TrailGraphEdge(
                id: TrailGraphEdgeID(wayID: 11, segmentIndex: 0),
                fromNodeID: 2,
                toNodeID: 3,
                lengthMeters: RouteGeometry.distanceMeters(from: Self.corner, to: Self.north),
                highway: "residential"
            ),
        ]
        return TrailMatcherGraphIndex(graph: TrailGraph(nodes: nodes, edges: edges), network: .walking)
    }

    private func projections(
        of coordinate: CLLocationCoordinate2D,
        within radius: Double
    ) -> [TrailMatcherGraphIndex.EdgeProjection] {
        var found: [TrailMatcherGraphIndex.EdgeProjection] = []
        index().forEachProjection(of: coordinate, within: radius) { found.append($0) }
        return found.sorted()
    }

    @Test
    func nearestEdgeComesFirstAndCarriesItsOffset() throws {
        // About 11 m north of the path's midpoint, and about 75 m west of the
        // street.
        let point = CLLocationCoordinate2D(latitude: 47.6301, longitude: 12.8610)
        let found = projections(of: point, within: 200)
        #expect(found.map(\.edgeIndex) == [0, 1])

        let nearest = try #require(found.first)
        let pathLength = index().edges[0].lengthMeters
        #expect(nearest.offsetMeters.isApproximatelyEqual(to: pathLength / 2, absoluteTolerance: 0.5))
        #expect(nearest.offRouteMeters.isApproximatelyEqual(to: 11.1, absoluteTolerance: 0.5))
        #expect(nearest.projectedCoordinate.latitude.isApproximatelyEqual(
            to: 47.6300,
            absoluteTolerance: 1e-6
        ))
        #expect(nearest.projectedCoordinate.longitude.isApproximatelyEqual(
            to: 12.8610,
            absoluteTolerance: 1e-6
        ))
    }

    @Test
    func edgeBeyondTheRadiusIsLeftOut() {
        let point = CLLocationCoordinate2D(latitude: 47.6301, longitude: 12.8610)
        #expect(projections(of: point, within: 30).map(\.edgeIndex) == [0])
        let farAway = CLLocationCoordinate2D(latitude: 47.6400, longitude: 12.8500)
        #expect(projections(of: farAway, within: 30).isEmpty)
    }

    @Test
    func endpointCostsInMetersAtBothEnds() {
        let index = index()
        let length = index.edges[1].lengthMeters
        let ends = index.endpoints(ofEdge: 1, atOffset: 40)
        #expect(ends.map(\.nodeID) == [2, 3])
        #expect(ends[0].cost.isApproximatelyEqual(to: 40, absoluteTolerance: 1e-9))
        #expect(ends[1].cost.isApproximatelyEqual(to: length - 40, absoluteTolerance: 1e-9))
    }

    @Test
    func weightedEndpointCostsTakeTheEdgesWeight() {
        let index = index()
        let length = index.edges[1].lengthMeters
        let weight = TrailGraphHighway.walkingCost(of: "residential")
        #expect(weight > 1)
        let ends = index.endpoints(ofEdge: 1, atOffset: 40, weighted: true)
        #expect(ends[0].cost.isApproximatelyEqual(to: 40 * weight, absoluteTolerance: 1e-9))
        #expect(ends[1].cost.isApproximatelyEqual(to: (length - 40) * weight, absoluteTolerance: 1e-9))
    }

    @Test
    func endpointCostIsNeverBelowZero() {
        let index = index()
        let length = index.edges[0].lengthMeters
        let ends = index.endpoints(ofEdge: 0, atOffset: length + 0.001)
        #expect(ends[1].cost == 0)
    }
}
