//
//  TrailLegRouterRegionCapTests.swift
//  OpenHikesTests
//
//  A drawn leg whose line runs through as many regions as one route may
//  fetch, and one that runs through one more.
//
//  Near the pole a z12 region narrows to under a kilometre, so a leg inside
//  the twenty-kilometre ceiling can run through more regions than the
//  provider fetches for one route. The provider fetches the first it is
//  handed and skips the rest, and the end's region is handed last, so the
//  graph a leg was routed over lacked the ground its end stands on, and the
//  maker kept *no mapped path here* for it. Both legs below run east along
//  85° N, the first ending in the twenty-fourth region and the second in
//  the twenty-fifth.
//
//  Through a provider over the app's own region grid, never the network —
//  see *Deliberate test seams*.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail leg router at the cap on regions one route fetches")
struct TrailLegRouterRegionCapTests {
    /// The row of z12 regions 85° N is in.
    private static let row = 6
    /// The column the legs start in, at 0.085° E.
    private static let firstColumn = 2048
    private static let start = CLLocationCoordinate2D(latitude: 85, longitude: 0.085)

    /// A leg east along the row from ``start`` to `endLongitude`, and a path
    /// from one end to the other that the end's region alone completes: one
    /// way from the start to a bend just inside the end's region, which every
    /// region it crosses answers with, and a second from the bend to the end,
    /// which only the end's region holds. The end is further from the first
    /// way than a tap may snap.
    private struct Leg {
        let ends: TrailLegEnds
        let lastColumn: Int
        let provider: GridTrailGraphProvider

        init(endingAt endLongitude: Double) {
            let zoom = TrailGraphSquareGrid.regionZoom
            let end = CLLocationCoordinate2D(latitude: 85, longitude: endLongitude)
            lastColumn = TrailGraphRegion(containing: end, zoom: zoom).x
            let bendLongitude = (Double(lastColumn) + 0.1) / Double(1 << zoom) * 360 - 180
            let nodes = [
                TrailGraphNode(id: 1, coordinate: start),
                TrailGraphNode(id: 2, coordinate: .init(latitude: 85, longitude: bendLongitude)),
                TrailGraphNode(id: 3, coordinate: end),
            ]
            let toBend = Self.way(1, from: nodes[0], to: nodes[1])
            let toEnd = Self.way(2, from: nodes[1], to: nodes[2])
            var graphs: [TrailGraphRegion: TrailGraph] = [:]
            for column in firstColumn...lastColumn {
                graphs[TrailGraphRegion(zoom: zoom, x: column, y: row)] = toBend
            }
            graphs[TrailGraphRegion(zoom: zoom, x: lastColumn, y: row)] = toBend.merging(toEnd)
            ends = TrailLegEnds(from: TrailWaypoint(coordinate: start), to: TrailWaypoint(coordinate: end))
            provider = GridTrailGraphProvider(graphs: graphs)
        }

        /// Every region along the row from the start's to the end's.
        var regions: [TrailGraphRegion] {
            (firstColumn...lastColumn).map { column in
                TrailGraphRegion(zoom: TrailGraphSquareGrid.regionZoom, x: column, y: row)
            }
        }

        private static func way(_ wayID: Int64, from start: TrailGraphNode, to end: TrailGraphNode) -> TrailGraph {
            TrailGraph(
                sorting: [start, end],
                edges: [
                    TrailGraphEdge(
                        id: TrailGraphEdgeID(wayID: wayID, segmentIndex: 0),
                        fromNodeID: start.id,
                        toNodeID: end.id,
                        lengthMeters: RouteGeometry.distanceMeters(from: start.coordinate, to: end.coordinate),
                        highway: "path"
                    ),
                ]
            )
        }
    }

    @Test("a leg through as many regions as one route fetches asks for every one, its end's last, and follows the path")
    func legAtTheCapAsksForItsEndsRegion() async throws {
        let leg = Leg(endingAt: 2.06)
        try #require(leg.regions.count == OverpassTrailGraphProvider.maximumPrefetchRegions)
        try #require(leg.ends.straightDistanceMeters <= OverpassTrailLegRouter.maximumLegMeters)
        let router = OverpassTrailLegRouter(provider: leg.provider)

        let route = try #require(await router.route(leg.ends))
        let fetched = await leg.provider.fetchedRegions()

        #expect(fetched == leg.regions)
        #expect(route.snap == .snapped, "the end's region holds the way to the end")
    }

    /// Too far apart rather than routed over the regions that fit: the
    /// regions left out are ones the line runs through, so *no mapped path
    /// here* would be an answer about ground nobody looked at, and the maker
    /// keeps it. Too far apart is what a leg that would cost more requests
    /// than it may is already told — put a point in the middle.
    @Test("a leg through one region more than one route fetches is too far apart, and asks for none")
    func legPastTheCapIsTooFarApart() async throws {
        let leg = Leg(endingAt: 2.135)
        try #require(leg.regions.count == OverpassTrailGraphProvider.maximumPrefetchRegions + 1)
        try #require(leg.ends.straightDistanceMeters <= OverpassTrailLegRouter.maximumLegMeters)
        let router = OverpassTrailLegRouter(provider: leg.provider)

        let route = try #require(await router.route(leg.ends))
        let fetched = await leg.provider.fetchedRegions()

        #expect(route.snap == .unmapped(.tooFarApart))
        #expect(fetched.isEmpty, "nothing should be downloaded for a leg that is refused on sight")
    }
}
