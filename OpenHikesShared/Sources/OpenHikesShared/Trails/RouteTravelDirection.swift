//
//  RouteTravelDirection.swift
//  OpenHikesShared
//

/// Which way along a route a hiker is going. Raw values are a storage format:
/// a walk in progress and the widget's snapshot both keep them.
public enum RouteTravelDirection: String, Codable, Sendable, Hashable {
    /// The way the route's distances run.
    case towardsEnd = "towardsEnd"
    /// Back towards the route's stored start.
    case towardsStart = "towardsStart"
}
