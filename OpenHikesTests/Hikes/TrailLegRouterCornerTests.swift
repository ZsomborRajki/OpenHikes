//
//  TrailLegRouterCornerTests.swift
//  OpenHikesTests
//
//  A drawn leg that runs through a third region on its way from the region
//  it starts in to the region it ends in.
//
//  The leg below is 1.36 km long, from the north-west of four z12 regions
//  meeting on the equator at Greenwich to the south-east one, and between
//  t ≈ 0.43 and t ≈ 0.70 it runs through the south-west one. The path
//  between its ends is three ways, and the middle one lies in the south-west
//  region alone, so the leg follows the path only when that region is asked
//  for. A corridor sampled every few kilometres never landed in it, and the
//  maker kept *no mapped path here* for a leg with a path along it.
//
//  Through a provider over the app's own region grid, never the network —
//  see *Deliberate test seams*.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import Testing

@Suite("Trail leg router across a region it only clips")
struct TrailLegRouterCornerTests {
    /// The four regions meeting at 0°, 0° on the z12 grid; the leg needs
    /// three of them.
    private enum Region {
        static let northWest = TrailGraphRegion(zoom: 12, x: 2047, y: 2047)
        static let southWest = TrailGraphRegion(zoom: 12, x: 2047, y: 2048)
        static let southEast = TrailGraphRegion(zoom: 12, x: 2048, y: 2048)
    }

    /// The path's four nodes: the leg's start in the north-west region, two
    /// in the south-west one, and the leg's end in the south-east one.
    private enum Node {
        static let start = TrailGraphNode(id: 1, coordinate: .init(latitude: 0.003, longitude: -0.007))
        static let firstBend = TrailGraphNode(id: 2, coordinate: .init(latitude: -0.001, longitude: -0.004))
        static let secondBend = TrailGraphNode(id: 3, coordinate: .init(latitude: -0.003, longitude: -0.001))
        static let end = TrailGraphNode(id: 4, coordinate: .init(latitude: -0.004, longitude: 0.003))
    }

    /// One way of one segment between two nodes.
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

    /// Each region answers with every way that crosses it, as Overpass and
    /// the routing archive do: the first way runs from the north-west region
    /// into the south-west one, the second lies in the south-west one alone,
    /// and the third runs from it into the south-east one.
    private static func provider() -> GridTrailGraphProvider {
        let first = way(1, from: Node.start, to: Node.firstBend)
        let second = way(2, from: Node.firstBend, to: Node.secondBend)
        let third = way(3, from: Node.secondBend, to: Node.end)
        return GridTrailGraphProvider(graphs: [
            Region.northWest: first,
            Region.southWest: first.merging(second).merging(third),
            Region.southEast: third,
        ])
    }

    private static let ends = TrailLegEnds(
        from: TrailWaypoint(coordinate: Node.start.coordinate),
        to: TrailWaypoint(coordinate: Node.end.coordinate)
    )

    @Test("a short leg asks for the region it clips between its ends, in the order it reaches them")
    func clippedRegionIsAsked() async throws {
        let provider = Self.provider()
        let router = OverpassTrailLegRouter(provider: provider)

        _ = try #require(await router.route(Self.ends))
        let fetched = await provider.fetchedRegions()

        #expect(fetched == [Region.northWest, Region.southWest, Region.southEast])
    }

    @Test("a leg follows a path through the region it clips")
    func pathThroughTheClippedRegionIsFollowed() async throws {
        let router = OverpassTrailLegRouter(provider: Self.provider())

        let route = try #require(await router.route(Self.ends))

        #expect(route.snap == .snapped, "a path joins the ends, through the south-west region")
        for bend in [Node.firstBend, Node.secondBend] {
            #expect(
                route.coordinates.contains { point in
                    point.latitude.isApproximatelyEqual(to: bend.coordinate.latitude, absoluteTolerance: 1e-9)
                        && point.longitude.isApproximatelyEqual(to: bend.coordinate.longitude, absoluteTolerance: 1e-9)
                },
                "the leg runs through node \(bend.id), in the south-west region"
            )
        }
    }
}

/// The app's z12 region grid, each region answering with a graph of its own
/// once it has been fetched, and remembering the order it was fetched in.
///
/// What the stubs in `TrailGraphProviderStubs.swift` cannot show: which of
/// the real grid's regions a leg's corridor names. A region never fetched is
/// one the cache does not hold, as in ``OverpassTrailGraphProvider``.
private actor GridTrailGraphProvider: TrailGraphProviding {
    private let graphs: [TrailGraphRegion: TrailGraph]
    private var fetched: [TrailGraphRegion] = []

    init(graphs: [TrailGraphRegion: TrailGraph]) {
        self.graphs = graphs
    }

    nonisolated func region(containing coordinate: CLLocationCoordinate2D) -> TrailGraphRegion? {
        let zoom = TrailGraphSquareGrid.regionZoom
        let count = 1 << zoom
        return TrailGraphRegion(
            zoom: zoom,
            x: SlippyTileMath.wrap(SlippyTileMath.tileX(coordinate.longitude, z: zoom), to: count),
            y: SlippyTileMath.clamp(SlippyTileMath.tileY(coordinate.latitude, z: zoom), to: count)
        )
    }

    func prefetch(around coordinate: CLLocationCoordinate2D) {
        guard let region = region(containing: coordinate), !fetched.contains(region) else { return }
        fetched.append(region)
    }

    /// Every fetched region the coordinates name, merged in the order they
    /// were fetched.
    func cachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> TrailGraph? {
        let named = Set(coordinates.compactMap(region(containing:)))
        var merged: TrailGraph?
        for region in fetched where named.contains(region) {
            guard let graph = graphs[region] else { continue }
            merged = merged?.merging(graph) ?? graph
        }
        return merged
    }

    func hasCompleteCachedGraph(covering coordinates: [CLLocationCoordinate2D]) -> Bool {
        Set(coordinates.compactMap(region(containing:))).isSubset(of: fetched)
    }

    func fetchedRegions() -> [TrailGraphRegion] {
        fetched
    }
}
