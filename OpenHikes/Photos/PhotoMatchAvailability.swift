//
//  PhotoMatchAvailability.swift
//  OpenHikes
//
//  Whether the photo section's caption can promise a library scan, kept from
//  one body pass to the next. ``Hike/canMatchLibraryPhotos(along:)`` can walk
//  and hash every point, six milliseconds on 20,000 of them, and
//  ``HikePhotoSection`` runs for every photo added, which changes nothing the
//  answer depends on.
//
//  Comparing the inputs is cheap, because `Array`'s `==` stops at shared
//  storage. Not prepared in a `.task`, so the pass that has the line already
//  says the right thing.
//

import Foundation
import OpenHikesData

/// Held in the section's `@State` and never observed: only the body that asks
/// draws from it.
final class PhotoMatchAvailability {
    nonisolated struct Inputs: Equatable, Sendable {
        /// What decides whether a walk yields a timeline.
        nonisolated struct Walk: Equatable, Sendable {
            let id: UUID
            let routeRevision: String?
            let startedAt: Date
            let endedAt: Date
            let coveredIntervals: [Double]
            let furthestDistanceMeters: Double
        }

        let hikeID: UUID
        let route: [RouteCoordinate]
        let walks: [Walk]

        @MainActor
        init(_ hike: Hike, along route: [RouteCoordinate]) {
            hikeID = hike.id
            self.route = route
            walks = (hike.walks ?? []).map { walk in
                Walk(
                    id: walk.id,
                    routeRevision: walk.routeRevision,
                    startedAt: walk.startedAt,
                    endedAt: walk.endedAt,
                    coveredIntervals: walk.coveredIntervals,
                    furthestDistanceMeters: walk.furthestDistanceMeters
                )
            }
        }
    }

    private var prepared: (inputs: Inputs, canMatch: Bool)?
    /// The real question unless a suite counts how often it is asked.
    private let evaluate: (Hike, [RouteCoordinate]) -> Bool

    init(evaluate: @escaping (Hike, [RouteCoordinate]) -> Bool = { $0.canMatchLibraryPhotos(along: $1) }) {
        self.evaluate = evaluate
    }

    /// Never for a deleted hike, whose walks trap when read.
    func canMatchLibraryPhotos(_ hike: Hike, along route: [RouteCoordinate]) -> Bool {
        guard hike.isAttached else { return false }
        let inputs = Inputs(hike, along: route)
        if let prepared, prepared.inputs == inputs { return prepared.canMatch }
        let canMatch = evaluate(hike, route)
        prepared = (inputs, canMatch)
        return canMatch
    }
}
