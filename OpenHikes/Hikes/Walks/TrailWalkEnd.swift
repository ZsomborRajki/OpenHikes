//
//  TrailWalkEnd.swift
//  OpenHikes
//
//  What ``TrailWalkSession`` answers when it is asked to end a walk.
//

import OpenHikesData

/// Three answers rather than an optional row: a store that refuses leaves the
/// walk *under way*, and a caller that took it for a walk too short to keep
/// would take its controls off screen.
enum TrailWalkEnd {
    /// Nothing to keep: under ``TrailWalkPolicy/minimumCoverageMeters``, along
    /// a hike that has gone away, or no walk to end.
    case discarded
    case kept(HikeWalk)
    /// Nothing was cleared and nothing was written: the walk can be ended
    /// again.
    case refused
}

extension TrailWalkEnd {
    /// For a caller that has nothing to say about a refusal.
    var walk: HikeWalk? {
        guard case let .kept(walk) = self else { return nil }
        return walk
    }
}
