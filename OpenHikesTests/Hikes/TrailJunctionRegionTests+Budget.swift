//
//  TrailJunctionRegionTests+Budget.swift
//  OpenHikesTests
//
//  What a provider's budgets make of a line's corridor. The corridor names
//  every region a searched leg crosses, and the provider spends its own
//  budgets over them: the network's on the first regions the line reaches,
//  a download's on the rest. And a region the corridor names that could not
//  be read is missing from the line's graph, as a point's region would be,
//  so a walk reads the line again and keeps the fork it found there.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import Testing

// swiftlint:disable no_magic_numbers

extension TrailJunctionRegionTests {
    /// A leg north along 15.00024° E from 80.0° N to 80.4° N: 44 km, which
    /// the finder still searches so far north, and which runs through 27
    /// regions, its ends' two among them, more than the network's budget.
    private static let farNorth = (
        start: CLLocationCoordinate2D(latitude: 80.0, longitude: 15.000_24),
        end: CLLocationCoordinate2D(latitude: 80.4, longitude: 15.000_24)
    )

    private static let farNorthLine = RouteProfile(route: [farNorth.start, farNorth.end].map(RouteCoordinate.init))

    /// The leg's regions, in the order it runs through them.
    private static var farNorthRegions: [TrailGraphRegion] {
        TrailGraphCorridor.regions(from: farNorth.start, to: farNorth.end, limit: 100)
    }

    /// The point `east` and `north` metres from where the leg crosses the
    /// middle latitude of `region`.
    private static func onFarNorthLeg(
        in region: TrailGraphRegion,
        _ east: Double = 0,
        _ north: Double = 0
    ) -> CLLocationCoordinate2D {
        let latitude = SlippyTileMath.center(z: region.zoom, x: region.x, y: region.y).latitude
        return CLLocationCoordinate2D(
            latitude: latitude + north / RouteGeometry.metersPerDegreeLatitude,
            longitude: farNorth.start.longitude + east
                / (RouteGeometry.metersPerDegreeLatitude * cos(latitude * .pi / 180))
        )
    }

    /// The last region the leg runs through before its end's.
    private static var farNorthForkRegion: TrailGraphRegion {
        farNorthRegions[farNorthRegions.count - 2]
    }

    /// Every region of the leg, ``farNorthForkRegion`` holding a fork on it:
    /// the trail goes on north, and an arm leaves it twenty degrees to the
    /// left, so a line walked north keeps right. The others hold nothing.
    private static func farNorthGraphs() -> [TrailGraphRegion: TrailGraph] {
        let regions = farNorthRegions
        let forkRegion = farNorthForkRegion
        let arm = 20 * Double.pi / 180
        var graphs = Dictionary(uniqueKeysWithValues: regions.map { ($0, TrailGraph.empty) })
        graphs[forkRegion] = TrailGraph(
            nodes: [
                TrailGraphNode(id: 1, coordinate: onFarNorthLeg(in: forkRegion, 0, -300)),
                TrailGraphNode(id: 2, coordinate: onFarNorthLeg(in: forkRegion)),
                TrailGraphNode(id: 3, coordinate: onFarNorthLeg(in: forkRegion, 0, 300)),
                TrailGraphNode(id: 4, coordinate: onFarNorthLeg(in: forkRegion, -300 * sin(arm), 300 * cos(arm))),
            ],
            edges: [
                JunctionFixture.edge(way: 1, index: 0, from: 1, to: 2),
                JunctionFixture.edge(way: 1, index: 1, from: 2, to: 3),
                JunctionFixture.edge(way: 2, index: 0, from: 2, to: 4),
            ]
        )
        return graphs
    }

    @Test("a leg through more regions than the network's budget reads the rest from a download, and its fork is said")
    func longLegReadsPastTheNetworkBudgetFromDownloads() async throws {
        let regions = Self.farNorthRegions
        let budget = OverpassTrailGraphProvider.maximumPrefetchRegions
        #expect(regions.count == 27, "precondition: more regions than the network's budget")
        let provider = GridTrailGraphProvider(graphs: Self.farNorthGraphs(), downloads: Set(regions))

        let found = try await TrailJunctionFinder.find(along: Self.farNorthLine, from: provider)

        #expect(found.junctions.map(\.towardsEnd) == [.keepRight])
        #expect(!found.isPartial)
        // The network's budget is spent on the first regions the line runs
        // through, and the rest are read off the device.
        #expect(await provider.fetchedRegions() == Array(regions.prefix(budget)))
        #expect(await provider.downloadedRegions() == Array(regions.dropFirst(budget)))
    }

    @Test("a leg through more regions than the network's budget asks the network for no more, and keeps the fork found past it")
    func longLegKeepsTheNetworkBudget() async throws {
        let regions = Self.farNorthRegions
        let budget = OverpassTrailGraphProvider.maximumPrefetchRegions
        let graphs = Self.farNorthGraphs()
        // What a read with the area downloaded found.
        let earlier = TrailJunctionFinder.junctions(
            along: Self.farNorthLine,
            in: try #require(graphs[Self.farNorthForkRegion])
        )
        try #require(earlier.count == 1, "precondition: the fork is on the leg")
        // The area gone: the regions past the network's budget can be read
        // from nothing.
        let provider = GridTrailGraphProvider(graphs: graphs)

        let found = try await TrailJunctionFinder.find(along: Self.farNorthLine, from: provider, keeping: earlier)

        #expect(await provider.fetchedRegions() == Array(regions.prefix(budget)))
        #expect(found.isPartial)
        #expect(!found.awaitsNetwork, "only a download fills a region past the network's budget")
        #expect(found.junctions == earlier)
    }

    @Test("a region a walked leg crosses between points that could not be fetched leaves the line partial, and keeps its fork")
    func unreadRegionBetweenPointsIsMissing() async throws {
        let whole = TrailJunctionFinder.junctions(along: Self.line, in: JunctionFixture.fork(inRegion: 0))
        try #require(whole.count == 1, "precondition: the fork is on the line")
        let refused = JunctionFixture.region(0)
        let zoom = TrailGraphSquareGrid.regionZoom
        let provider = RegionJunctionGraph(
            rule: { TrailGraphRegion(containing: $0, zoom: zoom) },
            graphs: [
                JunctionFixture.region(-1): JunctionFixture.trail(inRegion: -1),
                refused: JunctionFixture.fork(inRegion: 0),
                JunctionFixture.region(1): JunctionFixture.trail(inRegion: 1),
                JunctionFixture.region(2): JunctionFixture.fork(inRegion: 2),
                JunctionFixture.region(3): JunctionFixture.trail(inRegion: 3),
            ],
            refused: [refused]
        )

        let fresh = try await TrailJunctionFinder.find(along: Self.line, from: provider)
        let again = try await TrailJunctionFinder.find(along: Self.line, from: provider, keeping: whole)

        #expect(fresh.junctions.isEmpty)
        #expect(fresh.isPartial)
        #expect(fresh.awaitsNetwork)
        #expect(again.junctions == whole)
    }
}

// swiftlint:enable no_magic_numbers
