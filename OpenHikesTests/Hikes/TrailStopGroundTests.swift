//
//  TrailStopGroundTests.swift
//  OpenHikesTests
//
//  Which of the things the app's own map data holds near a spot is the one
//  that names it: the nearest named place within reach, and the named way
//  the spot stands on.
//
//  The two rules, asked of values built by hand. Nothing here reads a square
//  or a graph off the network — see *Deliberate test seams* in the repository
//  instructions.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Trail stop ground")
struct TrailStopGroundTests {
    /// A spot on a hillside, and offsets from it: a degree of latitude is
    /// about 111 km, so 0.0005° is some 55 m.
    private enum Spot {
        static let latitude: Double = 47.6300
        static let longitude: Double = 12.8600
        static let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)

        static func north(_ degrees: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude + degrees, longitude: longitude)
        }
    }

    // MARK: - Places

    @Test("the nearest named place within reach names the spot")
    func theNearestPlaceNames() {
        let places = [
            TrailPlace(coordinate: Spot.north(0.0010), name: "Kührointhütte", symbol: .shelter),
            TrailPlace(coordinate: Spot.north(0.0004), name: "Archenkanzel", symbol: .viewpoint),
        ]

        #expect(TrailStopGround.nearestName(among: places, to: Spot.coordinate) == "Archenkanzel")
    }

    /// The hut across the valley is not where the hiker is standing.
    @Test("a place further than a neighbour stands names nothing")
    func aDistantPlaceNamesNothing() {
        let places = [TrailPlace(coordinate: Spot.north(0.0030), name: "Watzmannhaus", symbol: .shelter)]

        #expect(TrailStopGround.nearestName(among: places, to: Spot.coordinate) == nil)
    }

    /// "Spring" would name every stop near a spring alike, which is the
    /// sameness the lookup exists to end.
    @Test("a place with no name of its own is passed over, however near")
    func anUnnamedPlaceIsPassedOver() {
        let places = [
            TrailPlace(coordinate: Spot.north(0.0001), symbol: .water),
            TrailPlace(coordinate: Spot.north(0.0008), name: "Schapbachalm", symbol: .shelter),
        ]

        #expect(TrailStopGround.nearestName(among: places, to: Spot.coordinate) == "Schapbachalm")
    }

    // MARK: - The path

    /// One way running north from the spot, in two segments.
    private static func graph(name: String?, hikingRoute: String? = nil, offset: Double = 0) -> TrailGraph {
        func node(_ id: Int64, _ north: Double) -> TrailGraphNode {
            TrailGraphNode(
                id: id,
                coordinate: CLLocationCoordinate2D(
                    latitude: Spot.latitude + north,
                    longitude: Spot.longitude + offset
                )
            )
        }
        return TrailGraph(
            nodes: [node(1, -0.001), node(2, 0.001), node(3, 0.003)],
            edges: [
                TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: 10, segmentIndex: 0),
                    fromNodeID: 1,
                    toNodeID: 2,
                    lengthMeters: 222,
                    name: name,
                    hikingRouteName: hikingRoute
                ),
                TrailGraphEdge(
                    id: TrailGraphEdgeID(wayID: 10, segmentIndex: 1),
                    fromNodeID: 2,
                    toNodeID: 3,
                    lengthMeters: 222,
                    name: name,
                    hikingRouteName: hikingRoute
                ),
            ]
        )
    }

    @Test("a spot on a named path is named by the path")
    func aPathNames() {
        let graph = Self.graph(name: "Rinnkendlsteig")
        #expect(TrailStopGround.trailName(at: Spot.coordinate, in: graph) == "Rinnkendlsteig")
    }

    @Test("the hiking route a path belongs to is the name a hiker follows")
    func theHikingRouteLeads() {
        let graph = Self.graph(name: "Forststraße", hikingRoute: "Watzmann-Rundweg")
        #expect(TrailStopGround.trailName(at: Spot.coordinate, in: graph) == "Watzmann-Rundweg")
    }

    @Test("a path with no name names nothing")
    func anUnnamedPathNamesNothing() {
        #expect(TrailStopGround.trailName(at: Spot.coordinate, in: Self.graph(name: nil)) == nil)
    }

    /// A stop is put down by a thumb, so a little off the way is on it — and
    /// the next valley's path is not.
    @Test("a path the spot does not stand on names nothing")
    func aPathElsewhereNamesNothing() {
        // About seventy-five metres east, at this latitude.
        let graph = Self.graph(name: "Rinnkendlsteig", offset: 0.0010)
        #expect(TrailStopGround.trailName(at: Spot.coordinate, in: graph) == nil)
    }

    /// *Unread* would have every leg that lands ask again.
    @Test("a launch with no graph to read answers that no named way runs here")
    func noGraphIsFinal() async {
        let ground = TrailStopGround(places: nil, graph: nil, elevation: nil)

        #expect(await ground.trail(at: Spot.coordinate) == .unnamed)
    }
}
