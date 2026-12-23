//
//  TrailStopGround.swift
//  OpenHikes
//
//  What the app's own map data says about a spot a hiker pressed: the place
//  standing there, the path under it, and how high it is. ``TrailStopNaming``
//  asks Apple, whose answer on a hillside is the postcode.
//
//  **Nothing here asks Overpass**, so its few slots stay for the requests a
//  hiker made. The places are read through ``PlaceSquareLibrary`` and never
//  through ``TrailPointSource``, whose second answer is Overpass. The trail
//  graph is read with ``TrailGraphProviding/cachedGraph(covering:)``, which
//  joins a download already under way and starts none.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

/// What the trail graph says is under a spot. *No named way runs here* is
/// final, and *the graph has not arrived* is worth asking again once a leg has
/// brought it (``TrailStopNamer``).
nonisolated enum TrailStopTrail: Equatable, Sendable {
    /// The path the spot is on, or the hiking route that path belongs to.
    case named(String)
    /// The graph was read, and no named way runs here.
    case unnamed
    /// The graph for this ground is not on the device.
    case unread
}

/// What the app's own data says about a spot.
nonisolated protocol TrailStopGroundReading: Sendable {
    /// The named place standing nearest the spot, within
    /// ``TrailStopGround/placeReachMeters``, or `nil`.
    @concurrent
    func placeName(near coordinate: CLLocationCoordinate2D) async -> String?

    /// The path or the hiking route the spot is on, and whether the graph that
    /// would say was there to read.
    @concurrent
    func trail(at coordinate: CLLocationCoordinate2D) async -> TrailStopTrail

    /// How high the spot stands, in metres, or `nil` where no height is known.
    @concurrent
    func height(at coordinate: CLLocationCoordinate2D) async -> Double?
}

/// The squares' and the trail graph's answers.
nonisolated struct TrailStopGround: TrailStopGroundReading {
    /// How far from a spot a place may stand and still name it: near enough
    /// that a hiker at the stop would say they were *at* it. Much tighter than
    /// the kilometre Apple's answer is allowed, because that one names an
    /// address and this one a neighbor.
    static let placeReachMeters: Double = 150

    /// How far from a mapped way a spot may stand and be on it. Slack for the
    /// thumb and not for the map: a routed leg ends on the way itself.
    static let trailReachMeters: Double = 30

    let places: PlaceSquareLibrary?
    let graph: (any TrailGraphProviding)?
    let elevation: (any CuratedElevationSourcing)?

    @concurrent
    func placeName(near coordinate: CLLocationCoordinate2D) async -> String? {
        guard let places else { return nil }
        let area = CommunitySearchArea(coordinate: coordinate, radiusMeters: Self.placeReachMeters)
        let boxes = CuratedTrailQuery.searchBoxes(for: area)
        guard case .places(let found)? = try? await places.places(
            in: boxes,
            showing: Set(TrailPlaceSymbol.allCases)
        ) else { return nil }
        return Self.nearestName(among: found, to: coordinate)
    }

    /// A launch with no graph at all answers *unnamed*, not *unread*: nothing
    /// can arrive later to ask again about.
    @concurrent
    func trail(at coordinate: CLLocationCoordinate2D) async -> TrailStopTrail {
        guard let graph else { return .unnamed }
        guard let region = try? await graph.cachedGraph(covering: [coordinate]) else { return .unread }
        return Self.trailName(at: coordinate, in: region).map(TrailStopTrail.named) ?? .unnamed
    }

    @concurrent
    func height(at coordinate: CLLocationCoordinate2D) async -> Double? {
        guard let elevation,
              let height = try? await elevation.heights(at: [coordinate]).first,
              height.isFinite else { return nil }
        return height
    }

    /// The name of the nearest named place within reach of `coordinate`. One
    /// with no name is passed over, or every stop near a spring would be called
    /// "Spring".
    static func nearestName(among places: [TrailPlace], to coordinate: CLLocationCoordinate2D) -> String? {
        places
            .filter { !$0.name.isEmpty }
            .map { (name: $0.name, meters: RouteGeometry.distanceMeters(from: coordinate, to: $0.clCoordinate)) }
            .filter { $0.meters <= placeReachMeters }
            .min { $0.meters < $1.meters }?
            .name
    }

    /// The name of the nearest named way within reach of `coordinate`
    /// (``TrailGraphEdge/displayName``). A plain walk of the region's edges,
    /// because an index built for one question would cost more than the
    /// question.
    static func trailName(at coordinate: CLLocationCoordinate2D, in graph: TrailGraph) -> String? {
        let nodes = graph.nodes.keyed(by: \.id)
        var best: (name: String, meters: Double)?
        for edge in graph.edges {
            guard let name = edge.displayName, !name.isEmpty,
                  let from = nodes[edge.fromNodeID], let to = nodes[edge.toNodeID] else { continue }
            let meters = RouteGeometry.project(
                coordinate,
                onSegmentFrom: from.coordinate,
                to: to.coordinate
            ).offRouteMeters
            guard meters <= trailReachMeters, meters < best?.meters ?? .infinity else { continue }
            best = (name, meters)
        }
        return best?.name
    }
}
