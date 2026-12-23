//
//  TrailDraftRecord.swift
//  OpenHikes
//
//  The half-drawn trail, kept across launches, in the **unmirrored** store
//  beside ``HikeLocalState``. A draft is one device's unfinished work:
//  mirrored, the last of two phones to write would win over a line that is
//  *being drawn*, and an unfinished trail would reach the hiker's other
//  devices.
//
//  There is one of these. ``TrailDraftStore`` rewrites the row it finds, and
//  there is no `#Unique`, because a uniqueness constraint turns a duplicate
//  into a silent upsert.
//

import Foundation
import SwiftData

@Model
public final class TrailDraftRecord {
    /// The points, in order. Their identities are not kept: they key a list's
    /// rows within one session.
    public var waypoints: [RouteCoordinate] = []

    /// What each of those points is called, in the same order, and empty for
    /// one nothing has named.
    ///
    /// The pairing by index is an invariant and not a type, so
    /// ``TrailDraftStore`` reads the names only when there are as many as there
    /// are points: a line with no names is better than a name beside the wrong
    /// point.
    public var waypointNames: [String] = []

    /// The places marked along it, in the order they were marked. Their
    /// identities *are* kept: the map, the editor and the drag name a place by
    /// its own, and a saved ``TrailPoint`` carries it.
    public var places: [TrailPlace] = []

    /// Whether the legs between them were following mapped paths. Part of the
    /// drawing and not a global preference, because it is about *this* trail.
    public var snapsToPaths = true

    /// Which network the draft asks to follow.
    public var travelMode = TrailTravelMode.hiking

    /// Whether a lone point is a destination, its start still open.
    public var startIsOpen = false

    /// Whether the route goes back to where it began.
    public var returnsToStart = false

    /// The ways the hiker picked over the router's own for legs of this drawing
    /// (``TrailLegChoice``).
    public var chosenLegs: [TrailLegChoice] = []

    public init(
        waypoints: [RouteCoordinate],
        waypointNames: [String],
        places: [TrailPlace],
        snapsToPaths: Bool,
        travelMode: TrailTravelMode = .hiking,
        startIsOpen: Bool = false,
        chosenLegs: [TrailLegChoice] = [],
        returnsToStart: Bool = false
    ) {
        self.returnsToStart = returnsToStart
        self.chosenLegs = chosenLegs
        self.waypoints = waypoints
        self.waypointNames = waypointNames
        self.places = places
        self.snapsToPaths = snapsToPaths
        self.travelMode = travelMode
        self.startIsOpen = startIsOpen
    }
}
