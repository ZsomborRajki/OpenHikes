//
//  TrailStop.swift
//  OpenHikes
//
//  A stop on a drawn trail, what it is to the route, and the row it fills.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData

/// One point a hiker put down.
///
/// Latitude and longitude, because a `CLLocationCoordinate2D` is not
/// `Equatable`, and an `@Observable` filters a same-value write only for a type
/// that is (*Render isolation, in practice* in `AGENTS.md`). The id is what a
/// row is keyed on, and survives the point being moved.
nonisolated struct TrailWaypoint: Identifiable, Hashable, Sendable {
    let id: UUID
    var latitude: Double
    var longitude: Double
    /// What this spot is called, or empty for one nothing has named, which
    /// reads as its ``TrailStopRole/title``.
    ///
    /// A search result's name is the hiker's choice. A name ``TrailStopNaming``
    /// looked up is a *description*, so it never overwrites one that is there,
    /// and moving the point drops it.
    var name: String = ""

    /// How high this spot stands, or `nil` until the elevation squares have
    /// said. A description too: a point that moves loses it, and it is not
    /// written down with the drawing.
    var heightMeters: Double?

    init(
        latitude: Double,
        longitude: Double,
        id: UUID = UUID(),
        name: String = "",
        heightMeters: Double? = nil
    ) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.name = name
        self.heightMeters = heightMeters
    }

    init(
        coordinate: CLLocationCoordinate2D,
        id: UUID = UUID(),
        name: String = "",
        heightMeters: Double? = nil
    ) {
        self.init(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            id: id,
            name: name,
            heightMeters: heightMeters
        )
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// The shape a saved route and a stored draft are both written in.
    var routeCoordinate: RouteCoordinate {
        RouteCoordinate(latitude: latitude, longitude: longitude)
    }
}

/// What a point is to the route it is in. Derived from its place in the list,
/// never stored, or a reorder would leave the role behind.
///
/// A one-point draft is a start, or a destination with the start still open
/// (``TrailDraft/startIsOpen``), never both.
nonisolated enum TrailStopRole: Hashable, Sendable {
    case end
    case start
    /// A stop along the way, by **its pin's number**: its place in the route
    /// counted from one, the start included, so adding a point at the end
    /// renumbers nothing.
    case stop(number: Int)

    /// - Parameter returnsToStart: the last point of a loop is a stop like the
    ///   others, because the route does not end there.
    static func of(waypointAt index: Int, in count: Int, returnsToStart: Bool = false) -> Self {
        if index == 0 { return .start }
        if index == count - 1, !returnsToStart { return .end }
        return .stop(number: index + 1)
    }

    /// What a row reads when nothing has named the point.
    var title: String {
        switch self {
        case .start: String(localized: "Start")
        case .stop(let number): String(localized: "Stop \(number)")
        case .end: String(localized: "Destination")
        }
    }

    /// The badge on a stop's card. Filled at the two ends, hollow in between.
    var systemImageName: String {
        switch self {
        case .start, .end: "circle.fill"
        case .stop: "circle"
        }
    }
}

/// One of VoiceOver's *Move Up* and *Move Down*.
nonisolated enum TrailStopStep: Sendable {
    case down, up
}

/// One row of the route list: a point, or a start or destination field still
/// waiting for one.
nonisolated enum TrailStopSlot: Hashable, Sendable, Identifiable {
    /// A field with nothing in it yet. The role is `.start` or `.end`.
    case open(TrailStopRole)
    case point(index: Int, id: UUID)

    var id: String {
        switch self {
        case .open(.start): "open-start"
        case .open: "open-end"
        case .point(_, let id): id.uuidString
        }
    }

    var waypointIndex: Int? {
        guard case .point(let index, _) = self else { return nil }
        return index
    }

    /// The waypoint's identity, or `nil` for an open field.
    var stopID: UUID? {
        guard case .point(_, let id) = self else { return nil }
        return id
    }

    /// The rows for `waypoints`: two open fields over none, one beside a lone
    /// point, and the points themselves from two on.
    static func rows(for waypoints: [TrailWaypoint], startIsOpen: Bool) -> [Self] {
        let points = waypoints.enumerated().map { Self.point(index: $0.offset, id: $0.element.id) }
        switch waypoints.count {
        case 0: return [.open(.start), .open(.end)]
        case 1: return startIsOpen ? [.open(.start)] + points : points + [.open(.end)]
        default: return points
        }
    }

    /// The list's rows after a drag: `sources` taken out of `ids` and put back
    /// in front of `target`, which is how iOS 27's `reorderContainer` reports a
    /// drop. `nil`, or a target that is moving or not there, is the end.
    static func rearranged(_ ids: [String], moving sources: [String], before target: String?) -> [String] {
        let (staying, moving) = ids.partitioned { sources.contains($0) }
        var rest = staying
        let index = target.flatMap { rest.firstIndex(of: $0) } ?? rest.endIndex
        rest.insert(contentsOf: moving, at: index)
        return rest
    }

    /// A drop as `onMove` reports it below iOS 27, in the terms
    /// ``rearranged(_:moving:before:)`` takes.
    ///
    /// `destination` counts the rows as they stood before the drop, so the row
    /// in front is the first one at or after it that did not move.
    static func drop(
        in ids: [String],
        moving offsets: IndexSet,
        to destination: Int
    ) -> (sources: [String], before: String?) {
        let sources = offsets.filter(ids.indices.contains).map { ids[$0] }
        let before = ids.dropFirst(max(destination, 0)).first { !sources.contains($0) }
        return (sources, before)
    }

    /// The drop that moves one row past its neighbor, or `nil` for a row with
    /// none that way. An open field is a neighbor too, which is how a lone stop
    /// changes ends.
    static func drop(
        in ids: [String],
        stepping id: String,
        _ step: TrailStopStep
    ) -> (sources: [String], before: String?)? {
        guard let position = ids.firstIndex(of: id) else { return nil }
        switch step {
        case .up: return position == 0 ? nil : ([id], ids[position - 1])
        case .down: return position == ids.count - 1 ? nil : ([id], ids.dropFirst(position + 2).first)
        }
    }
}

/// A point under a finger: which one, and where it is right now. The untracked
/// channel `TrailDraft.swift`'s header describes.
///
/// By its **place in the list**, because the map moves the *n*th pin and the
/// *n*th line. So the list must not change under a drag: a drawn line that
/// settles waits for the finger to let go (``TrailDraftController``).
nonisolated struct TrailWaypointDrag: Equatable, Sendable {
    let index: Int
    var latitude: Double
    var longitude: Double
    /// The leg that comes back to this point, when it is the start of a loop.
    /// `nil` otherwise.
    let returningLegIndex: Int?

    init(index: Int, coordinate: CLLocationCoordinate2D, returningLegIndex: Int? = nil) {
        self.index = index
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.returningLegIndex = returningLegIndex
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// The legs this point is an end of, in leg indices. Either may be out of
    /// range: the first point has nothing arriving and the last nothing
    /// leaving, except in a loop.
    var adjacentLegIndices: [Int] { [index - 1, index] + (returningLegIndex.map { [$0] } ?? []) }
}
