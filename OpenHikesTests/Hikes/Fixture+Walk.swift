//
//  Fixture+Walk.swift
//  OpenHikesTests
//
//  A finished walk, for the suites that need one and are not about its
//  figures.
//

import Foundation
import OpenHikesData
import SwiftData

extension Fixture {
    /// A walk of `hike` that has ended, in its context. A caller that wants
    /// another value sets it on the row.
    ///
    /// - Parameters:
    ///   - start: when it began. Without one, it ends now.
    ///   - seconds: how long it took, with no pause.
    ///   - meters: how much of the hike it covered, from its start. Without
    ///     one, half of its `distanceMeters`.
    ///   - alongItsLine: whether it names the hike's line as the one it was
    ///     along. Only then is the route read, which decodes it.
    @discardableResult static func walk(
        of hike: Hike,
        from start: Date? = nil,
        seconds: TimeInterval = 600,
        covering meters: Double? = nil,
        endReason: TrailWalkEndReason = .ended,
        alongItsLine: Bool = false
    ) -> HikeWalk {
        let startedAt = start ?? .now.addingTimeInterval(-seconds)
        let covered = meters ?? hike.distanceMeters / 2
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(seconds),
            activeSeconds: seconds,
            coveredIntervals: [0, covered],
            furthestDistanceMeters: covered,
            routeDistanceMeters: hike.distanceMeters,
            endReason: endReason,
            routeRevision: alongItsLine ? TrailWalkRecord.routeRevision(of: hike.route) : nil
        )
        hike.modelContext?.insert(walk)
        walk.hike = hike
        return walk
    }
}
