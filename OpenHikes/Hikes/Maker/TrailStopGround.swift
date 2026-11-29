//
//  TrailStopGround.swift
//  OpenHikes
//
//  What the app's own map data says about a spot a hiker pressed: the place
//  standing there, the path under it, and how high it is.
//
//  ``TrailStopNaming`` asks Apple what is at a coordinate, and on a hillside
//  the answer is the postcode — see ``TrailStopName``. OpenStreetMap knows the
//  hut, the saddle and the name of the path, and the elevation squares know
//  the height. Both were ruled out when stops were first named, on cost: a
//  name would have been an Overpass request per stop from a phone that earns a
//  `429` for a burst, and a height a billed call. Neither holds now. The
//  places and the heights are squares on the app's own tile server, kept on
//  the device once read, and the trail graph is the one the leg under the
//  stop is already routed over.
//
//  ## Nothing here asks Overpass
//
//  The place squares are read through ``PlaceSquareLibrary`` alone, never
//  through ``TrailPointSource``, whose second answer is Overpass. The trail
//  graph is read with ``TrailGraphProviding/cachedGraph(covering:)``, which
//  joins a download already under way and starts none. So a stop put down
//  where the squares cannot answer is simply not named from here, and the
//  maker's own requests stay the ones a hiker made.
//
//  A seam for the reason the other sources are — see *Deliberate test seams*
//  in the repository instructions. A suite hands the namer a stub or nothing.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// What the trail graph says is under a spot.
///
/// Three answers rather than a name or none, because *no named way runs
/// here* and *the graph for this ground has not arrived* are different news:
/// the first is final, and the second is worth asking again once a leg has
/// brought the graph — see ``TrailStopNamer``.
nonisolated enum TrailStopTrail: Equatable, Sendable {
    /// The path the spot is on, or the hiking route that path belongs to.
    case named(String)
    /// The graph was read, and no named way runs here.
    case unnamed
    /// The graph for this ground is not on the device, so nothing is known.
    case unread
}

/// What the app's own data says about a spot.
nonisolated protocol TrailStopGroundReading: Sendable {
    /// The named place standing nearest the spot, within
    /// ``TrailStopGround/placeReachMeters``, or `nil`.
    @concurrent
    func placeName(near coordinate: CLLocationCoordinate2D) async -> String?

    /// The path or the hiking route the spot is on, and whether the graph
    /// that would say was there to read.
    @concurrent
    func trail(at coordinate: CLLocationCoordinate2D) async -> TrailStopTrail

    /// How high the spot stands, in metres, or `nil` where no height is
    /// known.
    @concurrent
    func height(at coordinate: CLLocationCoordinate2D) async -> Double?
}

/// The squares' and the trail graph's answers.
nonisolated struct TrailStopGround: TrailStopGroundReading {
    /// How far from a spot a place may stand and still name it.
    ///
    /// A hut beside the path, the summit cross a few steps on, the spring
    /// below the junction: near enough that a hiker standing at the stop
    /// would say they were *at* it. Much tighter than the kilometre Apple's
    /// answer is allowed, because that one names an address and this one
    /// names a neighbour.
    static let placeReachMeters: Double = 150

    /// How far from a mapped way a spot may stand and be on it. A stop is
    /// put down by a thumb, and a routed leg ends on the way itself, so this
    /// is slack for the press rather than for the map.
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

    /// A launch with no graph at all answers *unnamed*, not *unread*: there
    /// is nothing that could arrive later to ask again about.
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

    /// The name of the nearest named place within reach of `coordinate`.
    ///
    /// A place with no name of its own is passed over rather than called by
    /// its kind: "Spring" would name every stop near a spring alike, which is
    /// the sameness this exists to end.
    static func nearestName(among places: [TrailPlace], to coordinate: CLLocationCoordinate2D) -> String? {
        places
            .filter { !$0.name.isEmpty }
            .map { (name: $0.name, meters: RouteGeometry.distanceMeters(from: coordinate, to: $0.clCoordinate)) }
            .filter { $0.meters <= placeReachMeters }
            .min { $0.meters < $1.meters }?
            .name
    }

    /// The name of the nearest named way within reach of `coordinate`: the
    /// hiking route it belongs to where it has one, and its own name
    /// otherwise — see ``TrailGraphEdge/displayName``.
    ///
    /// A plain walk of the region's edges. It runs once for a stop, off the
    /// main actor, and an index built for one question would cost more than
    /// the question.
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
