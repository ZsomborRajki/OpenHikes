//
//  WalkShareDrawing.swift
//  OpenHikes
//
//  What a share card is made from before anything is drawn: which photographs
//  are worth offering, and the trail as the drawings a card can carry. Apart
//  from ``WalkShareFlow``'s screen, which is all body code, so that this
//  stays in the coverage measurement.
//

import Algorithms
import Foundation
import OpenHikesData
import OpenHikesShared

/// What a card draws of the trail, each with the covered stretches.
nonisolated struct WalkShareDrawing: Sendable {
    let shape: WalkShareRouteShape
    let elevation: WalkShareElevationShape
    let track: WalkShareTrack

    static let empty = Self(shape: .empty, elevation: .empty, track: .empty)
}

extension WalkShareFlow {
    /// The hike's photographs worth offering: the walk's own first, then the
    /// rest, and none that was only ever a place in a `.gpx`.
    ///
    /// Nor a Wikimedia Commons copy (``HikePhoto/license``): its license asks
    /// for the author, the license and a link on anything made from it, and the
    /// card carries none of them.
    static func offered(_ photos: [HikePhoto], walkedFrom start: Date, to end: Date) -> [HikePhoto] {
        let walkedSpan = start...max(start, end)
        // `partitioned(by:)` answers (does not satisfy, satisfies), and each
        // half keeps the hike's order.
        let (others, walked) = photos.lazy
            .filter { !$0.recordsPlaceOnly && $0.license == nil }
            .partitioned { walkedSpan.contains($0.capturedAt) }
        return walked + others
    }

    static func offered(for walk: HikeWalk) -> [HikePhoto] {
        offered(walk.hike?.orderedPhotos ?? [], walkedFrom: walk.startedAt, to: walk.endedAt)
    }

    /// Off the main actor: a recorded trail is twenty thousand points, and the
    /// stretches walk the covered part of them again.
    ///
    /// - Parameter walked: whether `trail` is still the one `ranges` are meters
    ///   along. When it is not, nothing is marked as covered.
    @concurrent
    static func drawing(
        of ranges: [ClosedRange<Double>],
        along trail: RouteProfile?,
        walked: Bool
    ) async -> WalkShareDrawing {
        guard let trail else { return .empty }
        let stretches = walked ? await WalkHighlight.segments(covering: ranges, along: trail) : []
        let runs = trail.trailRuns
        let lines = runs.pointCount == trail.coordinates.count
            ? runs.walkedRuns.map { Array(trail.coordinates[$0]) }
            : [trail.coordinates]
        return WalkShareDrawing(
            shape: WalkShareRouteShape(fitting: trail.coordinates, walked: stretches, cutAt: runs),
            elevation: WalkShareElevationShape(
                samples: trail.samples,
                lengthMeters: trail.totalDistanceMeters,
                walked: walked ? ranges : []
            ),
            track: WalkShareTrack(lines: lines.filter { $0.count > 1 }, walked: stretches)
        )
    }
}
