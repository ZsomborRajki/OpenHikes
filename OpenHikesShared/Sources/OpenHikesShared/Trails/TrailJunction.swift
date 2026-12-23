//
//  TrailJunction.swift
//  OpenHikesShared
//
//  A place on a trail where another trail meets it, and which way the trail
//  goes on from there. The phone finds them (`TrailJunctionFinder`), and only
//  the answer crosses to the watch.
//
//  A junction carries an answer for both directions, because the same fork is
//  a *keep left* one way and a *turn sharp right* the other. `nil` is a
//  direction in which there is nothing to say.
//

import Foundation

public enum RouteTravelDirection: String, Codable, Sendable, Hashable, CaseIterable {
    case towardsEnd = "towardsEnd"
    case towardsStart = "towardsStart"
}

/// What a hiker has to do at a junction to stay on the trail. Raw values are
/// a wire format: they cross to the watch inside ``WatchTrailPackage``.
public enum JunctionManeuver: String, Codable, Sendable, Hashable, CaseIterable {
    /// Two or more ways go on ahead, and the trail is the leftmost.
    case keepLeft = "keepLeft"
    /// Two or more ways go on ahead, and the trail is the rightmost.
    case keepRight = "keepRight"
    case sharpLeft = "sharpLeft"
    case sharpRight = "sharpRight"
    /// The trail goes straight on between ways that leave close to it.
    case straight = "straight"
    case turnLeft = "turnLeft"
    case turnRight = "turnRight"

    /// For a glyph or a haptic that only has a side to say.
    public var side: Side {
        switch self {
        case .keepLeft, .turnLeft, .sharpLeft: .left
        case .keepRight, .turnRight, .sharpRight: .right
        case .straight: .ahead
        }
    }

    public enum Side: Sendable, Hashable {
        case ahead, left, right
    }

    public var symbolName: String {
        switch self {
        case .keepLeft: "arrow.up.left"
        case .keepRight: "arrow.up.right"
        case .turnLeft, .sharpLeft: "arrow.turn.up.left"
        case .turnRight, .sharpRight: "arrow.turn.up.right"
        case .straight: "arrow.up"
        }
    }
}

public struct TrailJunction: Codable, Sendable, Equatable, Hashable {
    /// On the scale the line is measured on where this is read: see
    /// ``WatchTrailPackage/junctions`` for the watch's.
    public var distanceMeters: Double
    /// What to do walking towards the line's last point, or `nil`.
    public var towardsEnd: JunctionManeuver?
    /// What to do walking towards its first point, or `nil`.
    public var towardsStart: JunctionManeuver?

    public init(
        distanceMeters: Double,
        towardsEnd: JunctionManeuver?,
        towardsStart: JunctionManeuver?
    ) {
        self.distanceMeters = distanceMeters
        self.towardsEnd = towardsEnd
        self.towardsStart = towardsStart
    }

    public func maneuver(traveling direction: RouteTravelDirection) -> JunctionManeuver? {
        switch direction {
        case .towardsEnd: towardsEnd
        case .towardsStart: towardsStart
        }
    }
}
