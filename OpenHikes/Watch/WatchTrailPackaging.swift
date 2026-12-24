//
//  WatchTrailPackaging.swift
//  OpenHikes
//
//  Turning a hike into the ``WatchTrailPackage`` a watch can hold.
//
//  The length is `Hike.distanceMeters` and the climb is counted over the whole
//  route, never the line sent, so both match what the phone shows.
//
//  The hike is read off the main actor, in a context made and dropped inside
//  one call, because `route` is external storage decoded whole and a watch
//  asking for a trail must not stall the phone in the hiker's hand.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import SwiftData

nonisolated enum WatchTrailPackaging {
    /// The package that answers `request`, or `nil` when there is nothing to
    /// send: a hike deleted or with no line, or a trail the watch already holds
    /// exactly this copy of.
    ///
    /// Stamped as the read starts, on the main actor, where an edit is saved,
    /// so the line a package carries is never older than its stamp says.
    ///
    /// - Parameter graph: the trail graph the package's junctions are read
    ///   from, or `nil` to send none.
    /// - Parameter fetch: the store's fetch of one hike, a seam so a suite can
    ///   see which thread it ran on.
    static func answer(
        to request: WatchTrailRequest,
        from container: ModelContainer,
        graph: (any TrailGraphProviding)? = nil,
        fetch: @Sendable (ModelContext, UUID) throws -> Hike? = SharedHikeCatalogPublisher.fetchHike
    ) async -> WatchTrailPackage? {
        let readAt = Date.now
        guard let input = await SharedHikeCatalogPublisher.routeInput(
            for: request.hikeID,
            in: container,
            fetch: fetch
        ).input,
            let package = await package(from: input, readAt: readAt, requestID: request.id, graph: graph)
        else { return nil }
        return request.needs(package) ? package : nil
    }

    /// A hike's trail to keep on the watch, or why there is none.
    enum SentTrail: Sendable {
        /// The store holds no such hike, or one with no line: nothing is owed
        /// for it.
        case gone
        case package(WatchTrailPackage)
        /// The read failed, which says nothing about the hike: still owed.
        case unavailable
    }

    /// `hikeID`'s trail, read and stamped as ``answer(to:from:graph:fetch:)``
    /// does, to send to the watch to keep.
    static func sentTrail(
        of hikeID: UUID,
        from container: ModelContainer,
        graph: (any TrailGraphProviding)? = nil,
        fetch: @Sendable (ModelContext, UUID) throws -> Hike? = SharedHikeCatalogPublisher.fetchHike
    ) async -> SentTrail {
        let readAt = Date.now
        switch await SharedHikeCatalogPublisher.routeInput(for: hikeID, in: container, fetch: fetch) {
        case .found(let input):
            guard let package = await package(from: input, readAt: readAt, graph: graph) else { return .gone }
            return .package(package)
        case .gone:
            return .gone
        case .failed:
            return .unavailable
        }
    }

    /// The package, or `nil` for a hike with no line to send.
    ///
    /// `readAt` is when `input` was read off the hike, and becomes
    /// ``WatchTrailPackage/sentAt``. Not when this finishes: two requests
    /// either side of an edit are packaged at once and can finish in either
    /// order.
    ///
    /// A trail graph that has to be downloaded first holds the package until it
    /// arrives, or the watch would tap at no fork for the whole walk.
    @concurrent
    static func package(
        from input: HikeRouteInput,
        readAt: Date = .now,
        requestID: UUID = UUID(),
        graph: (any TrailGraphProviding)? = nil
    ) async -> WatchTrailPackage? {
        assertOffMainThread("Packaging a route for the watch must stay off the main thread")
        guard input.route.count > 1 else { return nil }
        let kept = keptPoints(of: input.route)
        let points = kept.routeIndices.map { index in
            let coordinate = input.route[index]
            return WatchTrailPoint(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                // A non-finite height can reach the store, and `JSONEncoder`
                // refuses it: one `nan` would sink the whole transfer.
                elevationMeters: coordinate.elevation.flatMap { $0.isFinite ? $0 : nil }
            )
        }
        let climb = Self.climb(of: input.route)
        var package = WatchTrailPackage(
            hikeID: input.hikeID,
            title: input.title,
            tintHex: input.tintHex,
            totalDistanceMeters: input.totalDistanceMeters,
            points: points,
            pauseIndices: kept.pauseIndices,
            elevationGainMeters: climb.gainMeters,
            elevationLossMeters: climb.lossMeters,
            sentAt: readAt,
            requestID: requestID
        )
        let junctions = await Self.junctions(
            of: input,
            keptIndices: kept.routeIndices,
            readBy: WatchRouteTracker(package),
            graph: graph
        )
        package.junctions = Array(junctions.prefix(WatchTrailPackage.junctionBudget))
        return package
    }

    /// Which of the route's points cross, and which of them a pause arrives at:
    /// ``TrailRuns/keptPoints(pointBudget:pauseBudget:gapMeters:)``. As indices,
    /// so a kept point's height is its own.
    static func keptPoints(of route: [RouteCoordinate]) -> TrailRuns.KeptPoints {
        route.trailRuns.keptPoints(
            pointBudget: WatchTrailPackage.pointBudget,
            pauseBudget: WatchTrailPackage.pauseBudget
        ) { leg in
            RouteGeometry.distanceMeters(from: route[leg].clCoordinate, to: route[leg + 1].clCoordinate)
        }
    }

    /// The route's junctions, found along the whole route and placed where
    /// `tracker` reads them on the line the watch is sent.
    ///
    /// Leg by leg rather than scaled as a whole: dropping points takes more
    /// length out of a winding stretch than a straight one, which would
    /// misplace a junction on a long trail by hundreds of meters. Each is
    /// matched to the kept leg that spans it rather than the nearest one,
    /// because a trail that comes back past its own junction has two.
    ///
    /// - Parameter keptIndices: the route index of each point the watch is
    ///   sent, in order.
    private static func junctions(
        of input: HikeRouteInput,
        keptIndices: [Int],
        readBy tracker: WatchRouteTracker,
        graph: (any TrailGraphProviding)?
    ) async -> [TrailJunction] {
        guard graph != nil, keptIndices.count > 1 else { return [] }
        let profile = RouteProfile(route: input.route)
        let distances = profile.distances
        // Without a graph the trail is still worth sending, and the next
        // request asks again.
        let found = (try? await TrailJunctionFinder.junctions(along: profile, from: graph)) ?? []
        var leg = 0
        return found.compactMap { junction in
            // Both are in order along the line, so the leg only moves on.
            while leg < keptIndices.count - 2, distances[keptIndices[leg + 1]] < junction.distanceMeters {
                leg += 1
            }
            guard let coordinate = profile.coordinate(atDistance: junction.distanceMeters),
                  let along = tracker.trailDistance(
                      latitude: coordinate.latitude,
                      longitude: coordinate.longitude,
                      onLeg: leg
                  )
            else { return nil }
            return TrailJunction(
                distanceMeters: along,
                towardsEnd: junction.towardsEnd,
                towardsStart: junction.towardsStart
            )
        }
    }

    /// Climb and descent over the whole route, before decimation removes the
    /// rises between points. Through ``ElevationAccumulator``'s deadband, like
    /// every other climb in the app, with a pause ending the run.
    private static func climb(of route: [RouteCoordinate]) -> RouteElevationSummary {
        var accumulator = ElevationAccumulator()
        for point in route { accumulator.record(point) }
        return RouteElevationSummary(accumulator)
    }
}
