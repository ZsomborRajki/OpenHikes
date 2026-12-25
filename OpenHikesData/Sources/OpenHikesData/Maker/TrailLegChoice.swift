//
//  TrailLegChoice.swift
//  OpenHikesData
//
//  The way a hiker picked or drew for one leg of a drawn trail, kept with
//  the drawing.
//
//  **It cannot be worked out again**, unlike every other leg: asked about the
//  same two stops, the router answers with its own default, and nothing about
//  the stops says the hiker preferred another way. So the chosen way is kept
//  by the two places it runs between, and laid back over the router's answer
//  when that lands.
//
//  The whole shape and not an index into the router's alternatives, because a
//  router can answer in another order the next time.
//

import Foundation

nonisolated public struct TrailLegChoice: Codable, Hashable, Sendable {
    /// Where the leg starts and ends: the two stops' places, which are what the
    /// maker looks a leg up by.
    public var start: RouteCoordinate
    public var end: RouteCoordinate
    /// The way chosen, both ends included.
    public var coordinates: [RouteCoordinate]
    public var distanceMeters: Double
    /// Apple Maps' estimate for this way, or `nil` where only a distance was
    /// known.
    public var travelTime: TimeInterval?
    /// Whether the chosen shape includes an unchecked connector between a stop
    /// and the network. A later answer about another path cannot verify access
    /// along this one.
    public var hasUncheckedAccess: Bool

    public init(
        start: RouteCoordinate,
        end: RouteCoordinate,
        coordinates: [RouteCoordinate],
        distanceMeters: Double,
        travelTime: TimeInterval?,
        hasUncheckedAccess: Bool = false
    ) {
        self.start = start
        self.end = end
        self.coordinates = coordinates
        self.distanceMeters = distanceMeters
        self.travelTime = travelTime
        self.hasUncheckedAccess = hasUncheckedAccess
    }
}
