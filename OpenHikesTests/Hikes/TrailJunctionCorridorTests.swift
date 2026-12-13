//
//  TrailJunctionCorridorTests.swift
//  OpenHikesTests
//
//  The corridor a line's junctions are read over, where the grid is
//  awkward: across the antimeridian, at the projection's edge, and a line
//  that crosses the same regions again and again, which names each once.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import RealModule
import Testing

// swiftlint:disable no_magic_numbers

@Suite("Trail junction corridors across the date line, near the poles and over one ground again")
struct TrailJunctionCorridorTests {
    private static let zoom = TrailGraphSquareGrid.regionZoom

    private static func region(_ coordinate: CLLocationCoordinate2D) -> TrailGraphRegion {
        TrailGraphRegion(containing: coordinate, zoom: zoom)
    }

    /// A sparse leg east across the antimeridian, from the last column to
    /// the second, with a fork in the first, which neither point is in.
    @Test("a fork in the region a sparse leg crosses at the date line is said")
    func forkAcrossTheDateLine() async throws {
        let row = Self.region(CLLocationCoordinate2D(latitude: -16.5, longitude: -179.95)).y
        let middle = SlippyTileMath.center(z: Self.zoom, x: 0, y: row)
        let start = CLLocationCoordinate2D(latitude: middle.latitude, longitude: 179.95)
        let end = CLLocationCoordinate2D(latitude: middle.latitude, longitude: -179.85)
        try #require(Self.region(start).x == 4095 && Self.region(end).x == 1, "precondition: a column between")
        let metersPerDegreeLongitude = RouteGeometry.metersPerDegreeLatitude * cos(middle.latitude * .pi / 180)
        func at(_ east: Double, _ north: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(
                latitude: middle.latitude + north / RouteGeometry.metersPerDegreeLatitude,
                longitude: RouteGeometry.normalizedLongitude(middle.longitude + east / metersPerDegreeLongitude)
            )
        }
        let arm = 70 * Double.pi / 180
        let fork = TrailGraph(
            nodes: [
                TrailGraphNode(id: 1, coordinate: at(-300, 0)),
                TrailGraphNode(id: 2, coordinate: at(0, 0)),
                TrailGraphNode(id: 3, coordinate: at(300, 0)),
                TrailGraphNode(id: 4, coordinate: at(300 * sin(arm), 300 * cos(arm))),
            ],
            edges: [
                JunctionFixture.edge(way: 1, index: 0, from: 1, to: 2),
                JunctionFixture.edge(way: 1, index: 1, from: 2, to: 3),
                JunctionFixture.edge(way: 2, index: 0, from: 2, to: 4),
            ]
        )
        let line = RouteProfile(route: JunctionFixture.line([start, end]))
        let provider = GridTrailGraphProvider(graphs: [TrailGraphRegion(zoom: Self.zoom, x: 0, y: row): fork])

        let junctions = try await TrailJunctionFinder.junctions(along: line, from: provider)

        #expect(junctions.map(\.towardsEnd) == [.keepRight])
        let expected = RouteGeometry.distanceMeters(from: start, to: middle)
        #expect(try #require(junctions.first).distanceMeters.isApproximatelyEqual(to: expected, absoluteTolerance: 5))
        #expect(await provider.fetchedRegions().map(\.x) == [4095, 0, 1])
    }

    /// Points either side of the projection's edge, and a leg across the
    /// antimeridian beside the south pole's: none is a region past the
    /// edge, and finding their regions traps on none of them.
    @Test("legs at the projection's edge and past it name no region past it")
    func nearThePoles() {
        let points = [
            CLLocationCoordinate2D(latitude: 84.9, longitude: 10.0),
            CLLocationCoordinate2D(latitude: 85.05, longitude: 10.0),
            CLLocationCoordinate2D(latitude: 85.2, longitude: 10.0),
            CLLocationCoordinate2D(latitude: 89.99, longitude: 10.0),
            CLLocationCoordinate2D(latitude: -85.05, longitude: -179.999),
            CLLocationCoordinate2D(latitude: -84.95, longitude: 179.999),
        ]
        let line = RouteProfile(route: JunctionFixture.line(points))

        let corridor = TrailJunctionFinder.corridor(along: line, for: GridTrailGraphProvider(graphs: [:]))

        #expect(!corridor.isEmpty)
        #expect(corridor.allSatisfy { Mercator.isRepresentable(latitude: $0.latitude, longitude: $0.longitude) })
        #expect(Set(corridor.map(Self.region)).count == corridor.count)
    }

    /// A line back and forth along one searched leg through 27 regions far
    /// north, as a corrupt or adversarial file could be: each region is
    /// named once, in the order the line first reaches it.
    @Test("a line over the same regions again and again names each once, in the order it first reaches them")
    func repeatedGroundIsNamedOnce() {
        let south = CLLocationCoordinate2D(latitude: 80.0, longitude: 15.00024)
        let north = CLLocationCoordinate2D(latitude: 80.4, longitude: 15.00024)
        let line = RouteProfile(route: JunctionFixture.line((0..<2000).map { $0.isMultiple(of: 2) ? south : north }))

        let corridor = TrailJunctionFinder.corridor(along: line, for: GridTrailGraphProvider(graphs: [:]))

        #expect(corridor.map(Self.region) == TrailGraphCorridor.regions(from: south, to: north, limit: 100))
    }
}

// swiftlint:enable no_magic_numbers
