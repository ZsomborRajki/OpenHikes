//
//  TrailLeg.swift
//  OpenHikes
//
//  One stretch of the drawn line, and what happened when it was asked to
//  follow a real path.
//
//  The state is not a Boolean, because a straight leg can mean four things:
//  the hiker turned *Follow Paths* off, the answer has not come back, there
//  is no route, or a provider failed. Only the last is worth a retry, and
//  only the first is not worth a word.
//
//  **Nothing here may ever block drawing or saving.** Every case draws a
//  line, has a length and counts towards the total, because Overpass is run
//  by volunteers and does refuse.
//

import CoreLocation
import Foundation
import OpenHikesData

/// The two ends of one leg, which is what a resolved shape is looked up by.
///
/// Coordinates and not the waypoints' identities: the path between two places
/// does not change when the points around them are reordered or renumbered, so
/// most legs survive an edit. ``RouteCoordinate``, because MapKit's coordinate
/// is not `Hashable`.
nonisolated struct TrailLegEnds: Hashable, Sendable {
    let start: RouteCoordinate
    let end: RouteCoordinate

    init(from start: TrailWaypoint, to end: TrailWaypoint) {
        self.start = start.routeCoordinate
        self.end = end.routeCoordinate
    }

    init(start: RouteCoordinate, end: RouteCoordinate) {
        self.start = start
        self.end = end
    }

    var startCoordinate: CLLocationCoordinate2D {
        start.clCoordinate
    }

    var endCoordinate: CLLocationCoordinate2D {
        end.clCoordinate
    }

    /// The straight line between them, which every leg falls back to.
    var straightCoordinates: [RouteCoordinate] { [start, end] }

    var straightDistanceMeters: Double {
        RouteGeometry.distanceMeters(from: startCoordinate, to: endCoordinate)
    }
}

/// Why there is no usable route for the whole leg. The line stays visible and
/// can be saved.
nonisolated enum TrailLegGap: Equatable, Sendable {
    /// Apple Maps ended away from a stop, so the connector needs checking.
    case endpointOffNetwork
    /// No Apple Maps route exists for the chosen travel mode.
    case noDirections
    /// Neither end is near a trail, or the trail graph does not connect them.
    case noPathBetween
    /// The two points are further apart than one leg may ask about, or the line
    /// between them runs through more regions than one route fetches
    /// (``OverpassTrailLegRouter/maximumLegMeters``).
    case tooFarApart
}

/// What one leg of the drawn line currently is.
nonisolated enum TrailLegSnap: Equatable, Sendable {
    case directionsUnavailable(TrailDirectionsFailure)
    /// A straight line, because the hiker asked for one. The toggle is off.
    case freehand
    /// Overpass could not be asked.
    case refused(CuratedTrailOutage)
    /// A route has been asked for and has not come back. Drawn dashed.
    case routing
    /// It follows mapped paths.
    case snapped
    /// A route was not established for the whole leg.
    case unmapped(TrailLegGap)

    /// Whether this leg is still waiting for an answer: drawn dashed, and not
    /// asked about again.
    var isRouting: Bool { self == .routing }

    /// Whether asking again could change this.
    var isRetryable: Bool {
        switch self {
        case .refused, .directionsUnavailable: true
        case .freehand, .routing, .snapped, .unmapped: false
        }
    }

    /// Whether the line is straight because nobody could route it, not because
    /// the hiker asked for that. The map draws the two differently.
    var isDegraded: Bool {
        switch self {
        case .freehand, .routing, .snapped: false
        case .refused, .directionsUnavailable, .unmapped: true
        }
    }

    /// One short line about this leg, or `nil` for the two cases that worked.
    var notice: TrailLegNotice? {
        switch self {
        case .freehand, .snapped:
            nil
        case .refused(let outage):
            TrailLegNotice(
                text: outage.text,
                symbolName: "exclamationmark.triangle.fill",
                isWarning: true
            )
        case .directionsUnavailable(let failure):
            TrailLegNotice(
                text: failure.text,
                symbolName: "exclamationmark.triangle.fill",
                isWarning: true
            )
        case .unmapped(.noDirections):
            TrailLegNotice(
                text: String(localized: "No route found for this travel mode"),
                symbolName: "mappin.slash",
                isWarning: false
            )
        case .unmapped(.endpointOffNetwork):
            TrailLegNotice(
                text: String(localized: "Check access between the stops and the route"),
                symbolName: "exclamationmark.triangle.fill",
                isWarning: true
            )
        case .routing:
            TrailLegNotice(
                text: String(localized: "Finding a path…"),
                symbolName: "point.topleft.down.to.point.bottomright.curvepath",
                isWarning: false
            )
        case .unmapped(.noPathBetween):
            TrailLegNotice(
                text: String(localized: "No mapped path here"),
                symbolName: "mappin.slash",
                isWarning: false
            )
        case .unmapped(.tooFarApart):
            TrailLegNotice(
                text: String(localized: "Too far apart to follow a path"),
                symbolName: "mappin.slash",
                isWarning: false
            )
        }
    }
}

/// What to say about a leg, and how to draw it.
nonisolated struct TrailLegNotice: Equatable, Sendable {
    let text: String
    let symbolName: String
    /// Orange and a triangle, or neither.
    let isWarning: Bool
}

/// One way of getting from a leg's start to its end. A leg draws one and offers
/// the others, the grey lines a hiker taps, as ``TrailLeg/alternatives``.
nonisolated struct TrailLegPath: Equatable, Sendable {
    var coordinates: [RouteCoordinate]
    var distanceMeters: Double
    /// Apple Maps' own estimate, or `nil` where only a distance is known
    /// (``TrailDraft/travelTime(of:)``).
    var travelTime: TimeInterval?
    /// What a leg drawn along this way is, where that is not the leg's own
    /// state: the router's ways offered beside a remembered choice
    /// (``TrailLeg/taking(_:)``). `nil` for the ways of one answer, which share
    /// its state.
    var snap: TrailLegSnap?
}

/// One stretch of the drawn line, between two consecutive waypoints.
nonisolated struct TrailLeg: Identifiable, Equatable, Sendable {
    /// The waypoint this leg **arrives at**, whose row speaks for it. `var`
    /// because a leg that survives an edit is retargeted at whichever waypoint
    /// now arrives at its end.
    var id: UUID
    /// Where it runs between. What a late answer is matched against.
    let ends: TrailLegEnds
    /// The shape actually drawn, both endpoints included. Never fewer than two.
    var coordinates: [RouteCoordinate]
    /// Measured along ``coordinates``, so every figure is the length of the
    /// line on screen.
    var distanceMeters: Double
    var snap: TrailLegSnap
    /// See ``TrailLegPath/travelTime``.
    var travelTime: TimeInterval?
    /// The other ways the router found. Empty for anything but a routed leg.
    var alternatives: [TrailLegPath] = []

    var path: TrailLegPath {
        TrailLegPath(coordinates: coordinates, distanceMeters: distanceMeters, travelTime: travelTime)
    }

    /// The same leg with alternative `index` drawn and the current shape
    /// offered in its place, or `nil` for an index that is not there. A way
    /// with a ``TrailLegPath/snap`` of its own brings it, and the shape it
    /// displaces keeps the leg's.
    func choosing(alternative index: Int) -> Self? {
        guard alternatives.indices.contains(index) else { return nil }
        var chosen = self
        let taken = alternatives[index]
        var displaced = path
        if let own = taken.snap {
            displaced.snap = snap
            chosen.snap = own
        }
        chosen.alternatives[index] = displaced
        chosen.coordinates = taken.coordinates
        chosen.distanceMeters = taken.distanceMeters
        chosen.travelTime = taken.travelTime
        return chosen
    }

    /// The same leg with `choice` drawn: the alternative it matches if the
    /// router offered it again, and otherwise the choice itself, with the
    /// router's answer offered in its place.
    ///
    /// A shape no longer offered keeps its own access warning, because the new
    /// answer describes a different path, and the router's ways keep the
    /// answer's.
    func taking(_ choice: TrailLegChoice) -> Self {
        let way = choice.way
        guard way.coordinates != coordinates else { return self }
        if let index = alternatives.firstIndex(where: { $0.coordinates == way.coordinates }) {
            return choosing(alternative: index) ?? self
        }
        var taken = self
        taken.alternatives = ([path] + alternatives).map { offered in
            var offered = offered
            offered.snap = offered.snap ?? snap
            return offered
        }
        taken.coordinates = way.coordinates
        taken.distanceMeters = way.distanceMeters
        taken.travelTime = way.travelTime
        taken.snap = choice.hasUncheckedAccess ? .unmapped(.endpointOffNetwork) : .snapped
        return taken
    }

    /// Legs end to end, each join once: every leg carries both of its ends.
    static func flattened(_ legs: [Self]) -> [RouteCoordinate] {
        guard let first = legs.first else { return [] }
        var shape = first.coordinates
        for leg in legs.dropFirst() { shape.append(contentsOf: leg.coordinates.dropFirst()) }
        return shape
    }

    /// A leg that follows nothing yet. Every leg starts here, and the
    /// controller marks it ``TrailLegSnap/routing`` in the turn it asks.
    static func straight(arrivingAt id: UUID, along ends: TrailLegEnds) -> Self {
        Self(
            id: id,
            ends: ends,
            coordinates: ends.straightCoordinates,
            distanceMeters: ends.straightDistanceMeters,
            snap: .freehand
        )
    }
}

nonisolated extension TrailLeg {
    /// The leg a way the hiker chose or drew is, in `snap`, or settled as the
    /// way itself says. It arrives at no point until it is put in a route.
    init(_ way: TrailLegChoice, snap: TrailLegSnap? = nil) {
        self.init(
            id: UUID(),
            ends: way.ends,
            coordinates: way.coordinates,
            distanceMeters: way.distanceMeters,
            snap: snap ?? (way.hasUncheckedAccess ? .unmapped(.endpointOffNetwork) : .snapped),
            travelTime: way.travelTime
        )
    }
}

/// What the router came back with. It names no waypoint, because the answer
/// goes to whichever leg still has these two ends when it lands.
nonisolated struct TrailLegRoute: Equatable, Sendable {
    var coordinates: [RouteCoordinate]
    var distanceMeters: Double
    var snap: TrailLegSnap
    var travelTime: TimeInterval?
    /// Other paths between the same ends, best first.
    var alternatives: [TrailLegPath] = []

    /// The straight line between `ends`, in `snap`: what every refusal and
    /// every gap answers with.
    static func straight(along ends: TrailLegEnds, _ snap: TrailLegSnap) -> Self {
        Self(
            coordinates: ends.straightCoordinates,
            distanceMeters: ends.straightDistanceMeters,
            snap: snap
        )
    }
}

nonisolated extension TrailLegChoice {
    /// The chosen shape and the access status of that same leg.
    init(_ leg: TrailLeg) {
        self.init(leg.path, between: leg.ends)
        hasUncheckedAccess = leg.snap == .unmapped(.endpointOffNetwork)
    }

    /// `way`, chosen for the leg between `ends`.
    init(_ way: TrailLegPath, between ends: TrailLegEnds) {
        self.init(
            start: ends.start,
            end: ends.end,
            coordinates: way.coordinates,
            distanceMeters: way.distanceMeters,
            travelTime: way.travelTime
        )
    }

    var ends: TrailLegEnds { TrailLegEnds(start: start, end: end) }

    var way: TrailLegPath {
        TrailLegPath(coordinates: coordinates, distanceMeters: distanceMeters, travelTime: travelTime)
    }
}
