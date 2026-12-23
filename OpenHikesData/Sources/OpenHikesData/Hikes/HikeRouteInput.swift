//
//  HikeRouteInput.swift
//  OpenHikesData
//
//  What a hike looks like once it is off the main actor. A `Hike` is a `@Model`
//  and cannot cross an isolation boundary, so the widget's snapshots and the
//  package a watch is sent start from these values. One type for all of them,
//  so that every one says the same name.
//

import Foundation

nonisolated public struct HikeRouteInput: Sendable {
    public let hikeID: UUID
    /// ``Hike/displayTitle``, so the widget, the watch and the pinned-trail
    /// catalogue all say what the library says.
    public let title: String
    public let tintHex: String
    public let totalDistanceMeters: Double
    public let route: [RouteCoordinate]

    /// Not isolated: every field is a column of the model, read on the thread
    /// that owns the hike's context. That is the main actor for live fixes,
    /// and a context of its own off it for the rest.
    public init(hike: Hike) {
        self = Self(columnsOf: hike).replacingRoute(with: hike.route, distanceMeters: hike.distanceMeters)
    }

    /// Everything but the line, for one read elsewhere and added with
    /// ``replacingRoute(with:distanceMeters:)``: the selected trail's feed
    /// reads these on the main actor, where reading the route would decode it
    /// whole. The length goes with the line, because the context that reads it
    /// can hold a later save of the row.
    public init(columnsOf hike: Hike) {
        self.init(
            hikeID: hike.id,
            title: hike.displayTitle,
            tintHex: hike.tintHex,
            totalDistanceMeters: 0,
            route: []
        )
    }

    /// These values with `route`, and the length stored beside it, in place
    /// of their own.
    public func replacingRoute(with route: [RouteCoordinate], distanceMeters: Double) -> Self {
        Self(
            hikeID: hikeID,
            title: title,
            tintHex: tintHex,
            totalDistanceMeters: distanceMeters,
            route: route
        )
    }

    private init(hikeID: UUID, title: String, tintHex: String, totalDistanceMeters: Double, route: [RouteCoordinate]) {
        self.hikeID = hikeID
        self.title = title
        self.tintHex = tintHex
        self.totalDistanceMeters = totalDistanceMeters
        self.route = route
    }
}
