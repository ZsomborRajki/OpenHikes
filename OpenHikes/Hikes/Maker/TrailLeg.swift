//
//  TrailLeg.swift
//  OpenHikes
//
//  One stretch of the drawn line, and what happened when it was asked to
//  follow a real path.
//
//  Phase 1 drew a trail as a list of points and the straight lines between
//  them. A hiker planning a walk does not walk straight lines, so a leg is now
//  a thing in its own right: it has a shape that is not necessarily its two
//  endpoints, a length that is not necessarily the distance between them, and
//  a state that says which of those it is and why.
//
//  ## Why the state is not a Boolean
//
//  *Snapped or not* is the question the toggle asks, and it is the wrong
//  question to store. A straight leg can mean the hiker turned snapping off,
//  an answer has not come back, no route exists, or a provider failed. Only
//  the last can benefit from retrying. Flattening those states would
//  put the warning glyph on a hiker's own deliberate choice and put nothing at
//  all on a leg that is silently waiting. That is the same flattening
//  ``CuratedTrailNotice`` exists to undo one feature over, which is why the
//  refusal case carries that feature's ``CuratedTrailOutage`` rather than a
//  second spelling of the same three answers.
//
//  **Nothing here may ever block drawing.** Every case draws a line, has a
//  length and counts towards the total. A leg that could not be routed is a
//  leg the hiker can save, export and walk; it simply did not get the extra
//  the route would have added. Overpass rate limits have been hit in the
//  field, and an editor that stops working when a volunteer-run API is busy is
//  an editor that stops working.
//

import CoreLocation
import Foundation
import OpenHikesData

/// The two ends of one leg, which is what a resolved shape is looked up by.
///
/// Coordinates rather than the waypoints' identities, and that is what makes
/// the cache in ``OverpassTrailLegRouter`` worth having: the answer to *what
/// path runs between these two places* does not change when the points either
/// side of them are renumbered. A reorder, an insert and a delete all leave
/// most legs geometrically untouched, so most legs come back from the cache —
/// which is the whole of what Phase 3 needs from this phase.
///
/// ``RouteCoordinate`` rather than a pair of `CLLocationCoordinate2D`, for the
/// reason ``TrailWaypoint`` stores its own that way: MapKit's coordinate is
/// neither `Equatable` nor `Hashable`, and this type is a dictionary key.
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

    /// The straight line between them, which is what every leg falls back to.
    var straightCoordinates: [RouteCoordinate] { [start, end] }

    var straightDistanceMeters: Double {
        RouteGeometry.distanceMeters(from: startCoordinate, to: endCoordinate)
    }
}

/// A usable route was not established for the whole leg. The geometry stays
/// visible and saveable, with the reason shown beside its destination.
nonisolated enum TrailLegGap: Equatable, Sendable {
    /// Apple Maps ended away from a stop; the connector needs checking.
    case endpointOffNetwork
    /// No Apple Maps route exists for the chosen travel mode.
    case noDirections
    /// Neither end is near a trail, or the trail graph does not connect them.
    case noPathBetween
    /// The two points are further apart than one leg may ask about, or the
    /// line between them runs through more regions of the trail graph than
    /// one route fetches — see ``OverpassTrailLegRouter/maximumLegMeters``.
    case tooFarApart
}

/// What one leg of the drawn line currently is.
nonisolated enum TrailLegSnap: Equatable, Sendable {
    case directionsUnavailable(TrailDirectionsFailure)
    /// A straight line, because the hiker asked for one. The toggle is off.
    case freehand
    /// Overpass could not be asked. Carries the same three answers the
    /// curated work already reads out of a failed Overpass call.
    case refused(CuratedTrailOutage)
    /// A route has been asked for and has not come back. Drawn dashed.
    case routing
    /// It follows mapped paths.
    case snapped
    /// A route was not established for the whole leg.
    case unmapped(TrailLegGap)

    /// Whether this leg is still waiting for an answer, which is what the map
    /// draws as a dashed line and what keeps a second request for the same
    /// leg from being started beside the first.
    var isRouting: Bool { self == .routing }

    /// Whether asking again could change this. Provider failures can; the
    /// other states are either the hiker's own choice, pending, or an answer.
    var isRetryable: Bool {
        switch self {
        case .refused, .directionsUnavailable: true
        case .freehand, .routing, .snapped, .unmapped: false
        }
    }

    /// Whether the line is drawn as a settled straight line rather than as a
    /// path it followed — which the map needs to know because *straight
    /// because I asked for it* and *straight because nobody could route it*
    /// are not the same line.
    var isDegraded: Bool {
        switch self {
        case .freehand, .routing, .snapped: false
        case .refused, .directionsUnavailable, .unmapped: true
        }
    }

    /// One short line about this leg, or `nil` when there is nothing worth
    /// saying.
    ///
    /// `nil` for the two cases that worked: a snapped leg is what the toggle
    /// promised and a freehand leg is what the toggle says it is, and a label
    /// on either would be a label on a working screen — the reason
    /// ``CuratedTrailOutcome/notice`` answers `nil` for trails that arrived.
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

/// What to say about a leg, and how to draw the saying of it.
///
/// The same three fields ``CuratedTrailNotice`` publishes, for the same reason
/// and in the same shape: the glyph is the whole of the difference at a
/// glance, and whether it is a warning is what decides its colour. A struct
/// rather than a second enumeration because the cases it would have are
/// already ``TrailLegSnap``'s.
nonisolated struct TrailLegNotice: Equatable, Sendable {
    let text: String
    let symbolName: String
    /// Orange and a triangle, or neither. See ``CuratedTrailNotice/isWarning``.
    let isWarning: Bool
}

/// One way of getting from a leg's start to its end: the shape, how long it
/// is, and how long it takes when a router said.
///
/// A leg holds one of these as its drawn line and any others the router found
/// as ``TrailLeg/alternatives`` — the grey lines a hiker taps to choose between,
/// as in Apple Maps.
nonisolated struct TrailLegPath: Equatable, Sendable {
    var coordinates: [RouteCoordinate]
    var distanceMeters: Double
    /// Apple Maps' own estimate, or `nil` where only a distance is known — the
    /// trail graph's answers and every straight line. See
    /// ``TrailDraft/travelTime(of:)`` for what stands in.
    var travelTime: TimeInterval?
    /// What a leg drawn along this way is, where that is not the leg's own:
    /// the router's ways offered beside a remembered choice it no longer
    /// gives, whose answer said nothing about the choice — see
    /// ``TrailLeg/taking(_:)``. `nil` for the ways of one answer, which share
    /// its state.
    var snap: TrailLegSnap?
}

/// One stretch of the drawn line, between two consecutive waypoints.
nonisolated struct TrailLeg: Identifiable, Equatable, Sendable {
    /// The waypoint this leg **arrives at**.
    ///
    /// There is one leg per point after the first, so the arriving point names
    /// it — which is also where a list row draws it, because the row that
    /// shows how far along point *n* sits is the row the leg into point *n*
    /// belongs on.
    ///
    /// `var` because a leg is reused across a change to the list: the two
    /// places it runs between are what identify it, so a leg that survives a
    /// change is retargeted at whichever waypoint now arrives at its end
    /// rather than rebuilt from scratch. See ``TrailDraft``'s `rebuildLegs`.
    var id: UUID
    /// Where it runs between. What a resolved shape is cached by, and what an
    /// answer arriving late is matched against.
    let ends: TrailLegEnds
    /// The shape actually drawn, both endpoints included. Never fewer than
    /// two: a leg with nothing resolved is its own straight line.
    var coordinates: [RouteCoordinate]
    /// Measured along ``coordinates`` rather than between the ends, so the
    /// header, the rows and the saved hike are all the length of the line the
    /// hiker is looking at.
    var distanceMeters: Double
    var snap: TrailLegSnap
    /// See ``TrailLegPath/travelTime``.
    var travelTime: TimeInterval?
    /// The other ways the router found, each a choice the map offers. Empty for
    /// anything but a routed leg.
    var alternatives: [TrailLegPath] = []

    var path: TrailLegPath {
        TrailLegPath(coordinates: coordinates, distanceMeters: distanceMeters, travelTime: travelTime)
    }

    /// The same leg with alternative `index` drawn and the current shape offered
    /// in its place, or `nil` for an index that is not there. A way with a
    /// ``TrailLegPath/snap`` of its own brings it, and the shape it displaces
    /// keeps the leg's.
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
    /// router offered it again, and otherwise the choice itself with the router's
    /// answer offered in its place. What a hiker's earlier choice does to a
    /// fresh answer — see ``TrailLegChoice``. A shape no longer offered keeps
    /// its own access warning: the new answer describes a different path. The
    /// router's ways keep the answer's, so tapping one of them back draws what
    /// the router said about it rather than what was said about the choice.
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

    /// Legs end to end, each join once: every leg carries both of its ends, so
    /// the point where two meet is in the list twice before this runs. The
    /// shape a whole drawn line is saved, ranked against and labelled in.
    static func flattened(_ legs: [Self]) -> [RouteCoordinate] {
        guard let first = legs.first else { return [] }
        var shape = first.coordinates
        for leg in legs.dropFirst() { shape.append(contentsOf: leg.coordinates.dropFirst()) }
        return shape
    }

    /// A leg that follows nothing yet.
    ///
    /// Every leg starts here, including one about to be routed: the controller
    /// marks it ``TrailLegSnap/routing`` in the same turn it asks, so there is
    /// no frame in which a new leg is dashed before anybody has asked
    /// anything. A draft with no router — a preview, a suite about the pill —
    /// simply leaves them all like this.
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

/// A resolved leg: what the router came back with.
///
/// Its own type rather than a ``TrailLeg``, because the router knows nothing
/// about which waypoint a leg arrives at or where it sits in a list — it is
/// asked a question about two places and answers it. That is also what lets
/// an answer be applied to whichever leg still has those two ends when it
/// lands, rather than to the index it was asked about.
nonisolated extension TrailLeg {
    /// The leg a way the hiker chose or drew is: along it, in `snap`, or
    /// settled as the way itself says where none is given. Arriving at no
    /// point yet, which whoever puts it in a route says.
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

nonisolated struct TrailLegRoute: Equatable, Sendable {
    var coordinates: [RouteCoordinate]
    var distanceMeters: Double
    var snap: TrailLegSnap
    var travelTime: TimeInterval?
    /// Other paths between the same ends, best first. See ``TrailLeg/alternatives``.
    var alternatives: [TrailLegPath] = []

    /// The straight line between `ends`, in `snap`. What every refusal and
    /// every gap answers with, because a leg always draws something.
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
