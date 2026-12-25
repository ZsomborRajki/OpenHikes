//
//  TrailLegRouter.swift
//  OpenHikes
//
//  Making one leg of a drawn trail follow a real path, over the graph a
//  recording is matched against (``OverpassTrailGraphProvider``,
//  ``TrailMatcherGraphIndex``). `OpenHikesModel.TrailGraphProviders` says why
//  the maker's provider is one of its own.
//
//  This router alone builds its index over the roads as well as the trails, a
//  road costing more. What the graph cannot join, or could not be asked, goes
//  to Apple Maps' walking directions before it is drawn straight.
//
//  **A refusal is never cached**, or *Retry* would have nothing to do. A leg
//  the graph could not join while a region it crosses could not be fetched is
//  that region's refusal: the path may run through what is missing.
//
//  **An answer stands only on the ground it was worked out over.** A download
//  changes what the provider reads of every region it holds
//  (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``). So each
//  answer is kept with when an area holding each region of its corridor came
//  down, and is asked again once that differs. Only a download counts: a
//  region fetched later leaves an answer as it was, and so does an area being
//  deleted, because the provider keeps what it read out of it.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os

/// Where a leg's shape comes from. A protocol because the conformances reach
/// public services, and no suite may. ``TrailDraftController`` draws straight
/// legs when it has none.
nonisolated protocol TrailLegRouting: Sendable {
    /// The shape this leg should take, or `nil` when the question was
    /// cancelled, which must not be drawn as a failure.
    ///
    /// **Never throws.** Every failure comes back as a straight line with the
    /// reason it is straight, because a busy server must not stop a hiker
    /// drawing.
    @concurrent
    func route(_ ends: TrailLegEnds) async -> TrailLegRoute?
    /// Which of `legs`, all left with no mapped path, are to be asked about
    /// again: an area has come down over them since ``route(_:)`` answered.
    /// Asks nothing of the network.
    @concurrent
    func outdated(among legs: [TrailLegEnds]) async -> [TrailLegEnds]
}

nonisolated extension TrailLegRouting {
    /// None, for a router that reads no downloads.
    func outdated(among _: [TrailLegEnds]) -> [TrailLegEnds] { [] }
}

/// Legs routed over the OpenStreetMap walking graph.
actor OverpassTrailLegRouter: TrailLegRouting {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// How far from a mapped path a point may be and still mean that path. Wide
    /// enough for a thumb's miss, and narrow enough that a point in a trackless
    /// corrie finds nothing and stays where it was put.
    static let snapRadiusMeters = 100.0

    /// How much longer than the straight line a routed leg may be. Generous,
    /// because a path switchbacking up a face is several times the distance
    /// between its ends. It is there to bound Dijkstra: a leg across an
    /// unbridged river must give up, not search for a crossing ten kilometres
    /// away.
    static let maximumDetourFactor = 8.0

    /// Added to the budget above, for two points forty metres apart with a
    /// switchback between them.
    static let minimumDetourAllowanceMeters = 1000.0

    /// The longest leg this will ask about. Past it one leg would cost several
    /// Overpass requests for a line the hiker has given no shape, and the list
    /// asks for a point in the middle (``TrailLegGap/tooFarApart``). Near a
    /// pole a shorter leg is told the same: ``corridorFitsOneFetch(_:)``.
    static let maximumLegMeters = 20_000.0

    /// How many other ways a leg offers. Apple Maps shows at most three routes
    /// in all.
    static let maximumAlternatives = 2

    /// How much longer than the best an alternative may be. Half as long again
    /// is a real choice on foot; twice as long is a different walk.
    static let maximumAlternativeStretch = 1.5

    /// How much of an alternative may run along a route already offered.
    static let maximumSharedFraction = 0.7

    /// Where a coordinate lands on the nearest mapped path. Not `private`: the
    /// methods of the `private extension` below are `fileprivate`, and may not
    /// take a `private` type.
    struct SnapPoint {
        let edgeIndex: Int
        let coordinate: CLLocationCoordinate2D
        /// How far along its edge the projection sits, from the edge's
        /// `fromNodeID`.
        let offsetMeters: Double
    }

    /// A settled answer, and its ground when it was asked for. See
    /// ``ground(of:)``.
    private struct Settled: Sendable {
        let route: TrailLegRoute
        let ground: [TrailGraphRegion: Date]
    }

    private let provider: any TrailGraphProviding
    /// Asked when the graph has no answer.
    private let fallback: (any TrailLegRouting)?
    /// Bounded, because this router lives as long as the app.
    private var cache = TrailLegAnswerCache<Settled>()
    /// Readable for the suite that counts its builds.
    private(set) var index = TrailWalkingIndex()

    /// - Parameter fallback: Apple Maps' walking directions. `nil` in a suite
    ///   about the graph.
    init(provider: any TrailGraphProviding, fallback: (any TrailLegRouting)? = nil) {
        self.provider = provider
        self.fallback = fallback
    }

    /// The graph's answer, or Apple Maps' walking route when the graph has none
    /// and Apple does. The graph goes first because above the valley Apple has
    /// nothing a hiker would call a route.
    ///
    /// An answer is cached only when both questions were settled, and is handed
    /// back only while its ground is as it was. Apple's way beside a refused
    /// graph is drawn but not cached (``combining(_:with:)``).
    func route(_ ends: TrailLegEnds) async -> TrailLegRoute? {
        // Before the provider is asked, so that an area which comes down
        // meanwhile has this answer asked for again.
        let ground = ground(of: ends)
        if let cached = cache[ends] {
            if cached.ground == ground { return cached.route }
            cache.forget(ends)
        }
        guard let own = await graphRoute(ends) else { return nil }
        guard Self.asksFallback(own), let fallback else {
            return own.snap.isRetryable ? own : settling(own, for: ends, over: ground)
        }
        guard let other = await fallback.route(ends) else { return nil }
        let answer = Self.combining(own, with: other)
        guard !own.snap.isRetryable, !other.snap.isRetryable else { return answer }
        return settling(answer, for: ends, over: ground)
    }

    /// An area that has gone brought nothing, and an answer no longer kept
    /// counts as worked out with no area down.
    func outdated(among legs: [TrailLegEnds]) -> [TrailLegEnds] {
        legs.filter { ends in
            let settled = cache[ends]
            // *Edit Route* asks this router too, and can have been told of a
            // path since the maker was.
            if let settled, settled.route.snap != .unmapped(.noPathBetween) { return true }
            let before = settled?.ground ?? [:]
            return ground(of: ends).contains { region, arrival in
                before[region].map { arrival > $0 } ?? true
            }
        }
    }

    /// When an area holding each region of the leg's corridor came onto the
    /// device, for the regions one holds. Asked on every question, the cached
    /// ones included, so it has to stay synchronous and cheap.
    private func ground(of ends: TrailLegEnds) -> [TrailGraphRegion: Date] {
        let regions = Set(Self.corridor(along: ends).compactMap { provider.region(containing: $0) })
        return regions.reduce(into: [:]) { arrivals, region in
            arrivals[region] = provider.downloadArrival(of: region)
        }
    }

    /// What the trail graph says about `ends`, uncached, or `nil` when the
    /// question was cancelled.
    private func graphRoute(_ ends: TrailLegEnds) async -> TrailLegRoute? {
        guard ends.straightDistanceMeters <= Self.maximumLegMeters, Self.corridorFitsOneFetch(ends) else {
            return .straight(along: ends, .unmapped(.tooFarApart))
        }
        do {
            let assembled = try await provider.assembledGraph(covering: Self.corridor(along: ends))
            try Task.checkCancellation()
            let route = if let graph = assembled.graph, !graph.isEmpty {
                index.withIndex(of: graph) { Self.route(ends, using: &$0) }
            } else {
                TrailLegRoute.straight(along: ends, .unmapped(.noPathBetween))
            }
            // The provider skips a region it could not fetch. What the others
            // could not join, that one may, so its failure is the answer and
            // *Retry* can ask again.
            if route.snap != .snapped, let failure = assembled.failure { throw failure }
            return route
        } catch {
            // Cancelled: the draft changed under the question, and nobody is
            // waiting for a warning about it.
            guard let outage = CuratedTrailOutage(error) else { return nil }
            Self.logger.info(
                """
                A drawn leg could not be routed: \
                \(String(describing: outage), privacy: .public)
                """
            )
            return .straight(along: ends, .refused(outage))
        }
    }

    /// Remembers a settled answer with the ground it was asked about on, and
    /// hands it back. A refusal never reaches here.
    private func settling(
        _ route: TrailLegRoute,
        for ends: TrailLegEnds,
        over ground: [TrailGraphRegion: Date]
    ) -> TrailLegRoute {
        cache.store(Settled(route: route, ground: ground), for: ends)
        return route
    }

    /// The points a leg's graph has to cover: its two ends, and one in every
    /// region the straight line between them runs through, however briefly. A
    /// leg that clips a third region at its corner may have its path there.
    private static func corridor(along ends: TrailLegEnds) -> [CLLocationCoordinate2D] {
        [ends.startCoordinate]
            + TrailGraphCorridor.regionCenters(
                between: ends.startCoordinate,
                and: ends.endCoordinate,
                limit: OverpassTrailGraphProvider.maximumPrefetchRegions
            )
            + [ends.endCoordinate]
    }

    /// Whether a leg's corridor names no more regions than the provider fetches
    /// for one route.
    ///
    /// A leg within ``maximumLegMeters`` names more only beyond 82° of
    /// latitude. There it is too far apart: the provider would skip the regions
    /// past its limit, and the maker would keep *no mapped path here* about
    /// ground nobody fetched.
    private static func corridorFitsOneFetch(_ ends: TrailLegEnds) -> Bool {
        !TrailGraphCorridor.runsThroughMoreRegions(
            than: OverpassTrailGraphProvider.maximumPrefetchRegions,
            from: ends.startCoordinate,
            to: ends.endCoordinate
        )
    }
}

// MARK: - The routing itself

// `nonisolated` on the extension: an unannotated one is a main-actor context,
// where Dijkstra does not belong. The index is handed in `inout`, so its
// shortest-path cache is kept.
nonisolated private extension OverpassTrailLegRouter {
    /// A graph answer worth a second opinion. Too far apart is not one: Apple
    /// would route it, but the leg would still be a day's walk with no shape.
    static func asksFallback(_ route: TrailLegRoute) -> Bool {
        switch route.snap {
        case .unmapped(.noPathBetween), .refused: true
        default: false
        }
    }

    /// An Apple answer that draws a way, one that stops short of a stop
    /// included.
    static func followsAWay(_ route: TrailLegRoute) -> Bool {
        route.snap == .snapped || route.snap == .unmapped(.endpointOffNetwork)
    }

    /// What a leg the graph could not route is drawn as, once Apple has been
    /// asked too: Apple's way when it found one, and otherwise whichever answer
    /// could still change, so the leg keeps its *Retry*. Only when both are
    /// settled is it the graph's gap.
    static func combining(_ own: TrailLegRoute, with other: TrailLegRoute) -> TrailLegRoute {
        if followsAWay(other) { return atHikingPace(other) }
        return own.snap.isRetryable || !other.snap.isRetryable ? own : other
    }

    /// `route` without Apple's travel times, so that ``TrailDraft`` times every
    /// leg of a hike at one pace.
    static func atHikingPace(_ route: TrailLegRoute) -> TrailLegRoute {
        var paced = route
        paced.path.travelTime = nil
        paced.alternatives = route.alternatives.map { path in
            var path = path
            path.travelTime = nil
            return path
        }
        return paced
    }

    static func route(
        _ ends: TrailLegEnds,
        using index: inout TrailMatcherGraphIndex
    ) -> TrailLegRoute {
        guard let start = snapPoint(for: ends.startCoordinate, in: index),
              let end = snapPoint(for: ends.endCoordinate, in: index) else {
            return .straight(along: ends, .unmapped(.noPathBetween))
        }
        // Both ends on one edge: the edge itself is the way, with nothing to
        // offer beside it.
        guard start.edgeIndex != end.edgeIndex else {
            return route(along: [shape(through: nil, from: start, to: end, along: ends, in: index)])
        }
        guard let best = path(from: start, to: end, using: &index, ceiling: budget(along: ends)) else {
            return .straight(along: ends, .unmapped(.noPathBetween))
        }
        let paths = [best.path] + alternatives(to: best, from: start, to: end, using: &index)
        return route(along: paths.map { path in
            shape(through: path, from: start, to: end, along: ends, in: index)
        })
    }

    /// The first shape drawn, the rest offered beside it.
    static func route(along shapes: [[CLLocationCoordinate2D]]) -> TrailLegRoute {
        let paths = shapes.map { shape in
            TrailLegPath(
                coordinates: shape.map(RouteCoordinate.init),
                // Measured along the drawn shape, not the router's own cost, so
                // the header's number is the length of the line on screen.
                distanceMeters: RouteGeometry.lengthMeters(of: shape)
            )
        }
        return TrailLegRoute(path: paths[0], snap: .snapped, alternatives: Array(paths.dropFirst()))
    }

    /// The whole drawn shape of a snapped leg through `path`, or along the one
    /// edge both ends snapped onto.
    ///
    /// **It starts and ends at the waypoints, not at their projections.** A
    /// point stays where it was put, because turning snapping off could not put
    /// it back. That leaves a connector of at most ``snapRadiusMeters`` at
    /// either end.
    ///
    /// Two stops on one spot thin to a single point, and are then joined
    /// straight: a leg has a line.
    static func shape(
        through path: TrailMatcherGraphIndex.NodePath?,
        from start: SnapPoint,
        to end: SnapPoint,
        along ends: TrailLegEnds,
        in index: TrailMatcherGraphIndex
    ) -> [CLLocationCoordinate2D] {
        var shape = [ends.startCoordinate, start.coordinate]
        if let path {
            shape.append(contentsOf: path.nodes.compactMap { index.nodes[$0]?.coordinate })
        }
        shape.append(contentsOf: [end.coordinate, ends.endCoordinate])
        let thinned = TrailMatcher.deduplicated(shape)
        return thinned.count > 1 ? thinned : [ends.startCoordinate, ends.endCoordinate]
    }

    /// A way through the graph, and what it costs with the stretch of snapped
    /// edge at either end.
    struct FoundPath {
        let path: TrailMatcherGraphIndex.NodePath
        let total: Double
    }

    /// The cheapest way between the two edges the ends snapped onto, avoiding
    /// `banned` edges and costing no more than `ceiling` end to end. Four
    /// combinations, because a point part-way along an edge can leave it
    /// through either end.
    static func path(
        from start: SnapPoint,
        to end: SnapPoint,
        using index: inout TrailMatcherGraphIndex,
        ceiling: Double,
        banning banned: Set<Int> = []
    ) -> FoundPath? {
        var best: FoundPath?
        for (from, to) in product(endpoints(of: start, in: index), endpoints(of: end, in: index)) {
            let available = ceiling - from.cost - to.cost
            guard available >= 0,
                  let path = index.shortestPath(
                      from: from.nodeID,
                      to: to.nodeID,
                      maximumDistance: available,
                      bannedNodes: [],
                      bannedEdges: banned
                  ) else { continue }
            let total = from.cost + path.distance + to.cost
            if let current = best, current.total <= total { continue }
            best = FoundPath(path: path, total: total)
        }
        return best
    }

    /// How far a leg may wander before it is not the leg the hiker drew. In the
    /// walking index's cost, not metres, so it is stricter on roads: a leg
    /// mostly along a main road is one Apple Maps answers better.
    static func budget(along ends: TrailLegEnds) -> Double {
        min(
            maximumLegMeters,
            ends.straightDistanceMeters * maximumDetourFactor + minimumDetourAllowanceMeters
        )
    }

    /// Up to ``maximumAlternatives`` other ways between the same two snapped
    /// points.
    ///
    /// Not Yen's k-shortest paths: on a path network the second-shortest is the
    /// shortest with one corner cut differently. Each round bans the **middle
    /// half** of every path found so far, so what comes back has to leave the
    /// others and rejoin them. It goes through the same four combinations,
    /// because the best may leave its edge through a node an alternative has no
    /// use for.
    static func alternatives(
        to best: FoundPath,
        from start: SnapPoint,
        to end: SnapPoint,
        using index: inout TrailMatcherGraphIndex
    ) -> [TrailMatcherGraphIndex.NodePath] {
        let ceiling = best.total * maximumAlternativeStretch
        var offered = [best.path]
        while offered.count <= maximumAlternatives {
            let banned = offered.reduce(into: Set<Int>()) { banned, path in
                banned.formUnion(middleEdges(of: path, in: index))
            }
            guard !banned.isEmpty,
                  let candidate = path(from: start, to: end, using: &index, ceiling: ceiling, banning: banned),
                  isDistinct(candidate.path, from: offered, in: index) else { break }
            offered.append(candidate.path)
        }
        return Array(offered.dropFirst())
    }

    /// Every edge that reaches into the middle half of `path`, however short
    /// the path, so that one of a single edge still has something to be
    /// different from.
    static func middleEdges(
        of path: TrailMatcherGraphIndex.NodePath,
        in index: TrailMatcherGraphIndex
    ) -> Set<Int> {
        let middle = (path.distance / 4)...(path.distance * 3 / 4)
        var traveled = 0.0
        var banned = Set<Int>()
        for edge in path.edgeIndices {
            let cost = index.cost(ofEdge: edge)
            if (traveled...(traveled + cost)).overlaps(middle) { banned.insert(edge) }
            traveled += cost
        }
        return banned
    }

    static func isDistinct(
        _ candidate: TrailMatcherGraphIndex.NodePath,
        from offered: [TrailMatcherGraphIndex.NodePath],
        in index: TrailMatcherGraphIndex
    ) -> Bool {
        guard candidate.distance > 0 else { return false }
        let own = Set(candidate.edgeIndices)
        return offered.allSatisfy { path in
            let shared = own.intersection(path.edgeIndices)
                .reduce(0) { $0 + index.cost(ofEdge: $1) }
            return shared <= candidate.distance * maximumSharedFraction
        }
    }

    /// The two nodes a snapped point can leave its edge through, and what
    /// reaching each costs in the index's own units.
    static func endpoints(
        of point: SnapPoint,
        in index: TrailMatcherGraphIndex
    ) -> [TrailMatcherGraphIndex.Endpoint] {
        index.endpoints(ofEdge: point.edgeIndex, atOffset: point.offsetMeters, weighted: true)
    }

    /// The nearest mapped path to `coordinate` within ``snapRadiusMeters``, or
    /// `nil`. Through the index's spatial grid: a z12 tile of Alpine mapping is
    /// thousands of segments.
    static func snapPoint(
        for coordinate: CLLocationCoordinate2D,
        in index: TrailMatcherGraphIndex
    ) -> SnapPoint? {
        var best: TrailMatcherGraphIndex.EdgeProjection?
        index.forEachProjection(of: coordinate, within: snapRadiusMeters) { projection in
            guard projection.offRouteMeters < best?.offRouteMeters ?? .infinity else { return }
            best = projection
        }
        return best.map { projection in
            SnapPoint(
                edgeIndex: projection.edgeIndex,
                coordinate: projection.projectedCoordinate,
                offsetMeters: projection.offsetMeters
            )
        }
    }
}
