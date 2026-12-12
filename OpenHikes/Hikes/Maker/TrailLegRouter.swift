//
//  TrailLegRouter.swift
//  OpenHikes
//
//  Making one leg of a drawn trail follow a real path.
//
//  The machinery under this is entirely borrowed, and that is the point of the
//  phase rather than an economy: ``OverpassTrailGraphProvider`` already
//  downloads the OpenStreetMap walking graph a tile at a time, caches it on
//  disk for a month, coalesces concurrent requests for the same tile and backs
//  off when Overpass says to; ``TrailMatcherGraphIndex`` already indexes that
//  graph spatially and runs Dijkstra over it. A recording uses both to work
//  out where a hiker *went*. This asks the same two types where a hiker
//  *could* go, though not the same provider: a drawing routes over the roads
//  that join trails, which the recording's trails-only graph leaves out, so
//  the maker has a provider and a disk cache of its own, and the two share
//  only Overpass's retry deadline. The maker's provider reads its regions
//  from an archive of trails and roads on the OpenHikes tile server first
//  (``RoutingGraphArchive``), and asks Overpass only where that cannot
//  answer. See `OpenHikesModel.makeTrailMaker`.
//
//  ## One request per leg, and they are asked one at a time
//
//  Each leg names a corridor — its two ends plus a point in every region the
//  straight line between them runs through, from ``TrailGraphCorridor`` — and
//  asks the provider for the graph covering it. A hiker putting down twenty
//  points therefore asks nineteen questions rather than one per tap of the
//  map, and most of them are answered from the tile the previous leg already
//  downloaded.
//
//  The legs are routed **sequentially** by ``TrailDraftController`` rather
//  than concurrently, and that is a manners decision about a volunteer-run
//  API: nineteen parallel requests from one phone is the shape that earns a
//  `429`, and the `429` has been hit in the field. Sequential also makes the
//  provider's in-flight coalescing do its job — the second leg of a walk asks
//  for a tile the first is already downloading, and joins it instead of
//  opening a second connection.
//
//  ## Roads, and Apple Maps behind them
//
//  The graph has the roads that join trails in it as well as the trails —
//  see ``TrailGraphHighway`` — and this router alone builds its index over
//  both, costing a road more than a path. A recording still sees trails only.
//  A leg the graph still cannot join, or that Overpass would not answer for,
//  is put to Apple Maps' walking directions before it is drawn straight; see
//  ``OverpassTrailLegRouter/route(_:)``.
//
//  ## What is cached here, and what deliberately is not
//
//  Settled answers are cached by ``TrailLegEnds``, so toggling snapping off
//  and on again costs nothing, and so Phase 3's reorder — which moves rows
//  around without moving anything on the ground — re-resolves only the legs
//  whose two ends actually changed. **A refusal is never cached**, because
//  *Retry* would then have nothing to do — and a leg the graph could not join
//  while a region it crosses could not be fetched is that region's refusal,
//  not an answer: the path may run through the region that is missing. The
//  cache is bounded, oldest first, because the router outlives every drawing
//  — see ``TrailLegAnswerCache``.
//
//  **An answer stands only on the ground it was worked out over.** A
//  download changes what the provider reads of every region it holds — a
//  region kept from the server or Overpass gives way to the download's
//  (``TrailGraphSquareLibrary/downloadSupersedes(_:readOver:)``), and one
//  that could not be fetched is read off the device — and the router would
//  otherwise go on answering from before it for as long as the app runs. So
//  each answer is kept with when an area holding each region of its
//  corridor came down, read before the provider is asked, and is asked again
//  once that differs: an area came down over the leg, or was replaced by
//  another build. Both kinds of settled answer go that way, the one worked
//  out over every region the leg crosses and the one drawn along half a
//  graph while a region could not be fetched. Per region, so an area
//  elsewhere costs a leg nothing; and only a download, which the device
//  itself can date. The network giving that missing region later, or a
//  region refreshed after a month, leaves an answer as it was, as before.
//
//  An area going changes nothing the provider reads, whether or not the
//  date moves with it: the provider keeps what it read out of the area as
//  current, the newest build that held the region, and so a router made
//  afresh draws the leg as the one that kept it.
//
//  One built index is kept beside it, keyed on the graph it was built over.
//  Consecutive legs of one walk are in one area, so the second leg onwards
//  usually reuses it; a leg that reaches into a new tile, or meets a region
//  that has arrived or been fetched again since, pays for a rebuild, which is
//  the honest price of a different graph. Only one, because a drawn trail is
//  a walk rather than a tour of the country, and an index over a z12 tile is
//  not a thing to keep several of.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import os

/// Where a leg's shape comes from.
///
/// A protocol for the reason ``CuratedTrailSourcing`` is one: the conformance
/// below reaches a volunteer-run public API, and no suite may. It is also the
/// seam a preview and a launch with no graph provider go through by simply
/// not having one — see ``TrailDraftController``, which draws straight legs
/// when this is absent rather than pretending to route them.
nonisolated protocol TrailLegRouting: Sendable {
    /// The shape this leg should take, or `nil` when the question was
    /// cancelled and there is nothing to say about it.
    ///
    /// **Never throws, and never answers with nothing to draw.** Every
    /// failure Overpass can produce comes back as a straight line wearing the
    /// reason it is straight, because a hiker drawing a trail must not be
    /// stopped by a busy server. `nil` is reserved for cancellation, which is
    /// not a failure and must not be drawn as one — the same carve-out
    /// ``CuratedTrailOutage/init(_:)`` makes for the same two spellings of it.
    @concurrent
    func route(_ ends: TrailLegEnds) async -> TrailLegRoute?
}

/// Legs routed over the OpenStreetMap walking graph.
actor OverpassTrailLegRouter: TrailLegRouting {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// How far from a mapped path a tapped point may be and still be taken to
    /// mean that path, in metres.
    ///
    /// The number that decides *does this snap at all*, so it is the number
    /// the phase's "must not snap to something absurd" rests on. A hiker
    /// drawing at the zoom this is used at is aiming at a line they can see,
    /// and a hundred metres is about as far as two Alpine paths are from each
    /// other where it matters — wide enough that a thumb-width miss still
    /// finds the path that was aimed at, narrow enough that a point put down
    /// in a trackless corrie finds nothing and stays where it was put.
    static let snapRadiusMeters = 100.0

    /// How much longer than the straight line a routed leg may be.
    ///
    /// Generous on purpose, because the case this would wrongly reject is the
    /// commonest good one: a path switchbacking up a face is several times
    /// the distance between its ends, and a hiker drawing a climb is drawing
    /// exactly that. What it is actually for is bounding Dijkstra — the
    /// budget is handed to ``TrailMatcherGraphIndex/shortestPath(from:to:maximumDistance:bannedNodes:bannedEdges:)``
    /// as its `maximumDistance`, so a leg between two points on either side
    /// of an unbridged river explores a bounded neighbourhood and gives up,
    /// rather than walking the whole tile to find a crossing ten kilometres
    /// away that no hiker meant.
    static let maximumDetourFactor = 8.0

    /// Added to the budget above, so a short leg is not held to a share of
    /// almost nothing. Two points forty metres apart with a switchback
    /// between them are a normal thing to draw.
    static let minimumDetourAllowanceMeters = 1000.0

    /// The longest leg this will ask about, in metres.
    ///
    /// A leg is the stretch between two points a hiker tapped, and twenty
    /// kilometres of it is already a day's walk in one tap. Past that the
    /// corridor spans enough z12 tiles that one leg would spend several
    /// Overpass requests to route a line the hiker has given no shape to, and
    /// the honest answer is that they should put a point in the middle. Said
    /// out loud in the list rather than silently left straight — see
    /// ``TrailLegGap/tooFarApart``. Near a pole, where a region narrows, a
    /// shorter leg is told the same once its line runs through more regions
    /// than one route fetches — see ``corridorFitsOneFetch(_:)``.
    static let maximumLegMeters = 20_000.0

    /// How many other ways a leg offers beside the one it draws — Apple Maps
    /// shows at most three routes in all.
    static let maximumAlternatives = 2

    /// How much longer than the best an alternative may be. A route half as
    /// long again is a real choice on foot; twice as long is a different walk.
    static let maximumAlternativeStretch = 1.5

    /// How much of an alternative may run along a route already offered.
    static let maximumSharedFraction = 0.7

    /// The graph index that was last built, and the graph it was built over.
    ///
    /// Keyed on the graph rather than on the regions it covers, because the
    /// same regions answer with a different graph once one that was missing
    /// arrives, or one that expired is fetched again. Comparing costs next to
    /// nothing beside what each leg already pays: the provider hands back the
    /// graph it keeps for a leg in one region, whose storage this shares, so
    /// the arrays compare by identity; a leg across several is a graph the
    /// provider has just merged and sorted, and one pass comparing it is
    /// cheaper than that merge, let alone an index build.
    ///
    /// Keeping the graph costs its nodes and no more, for as long as the
    /// router lives: the index holds the graph's own array of edges rather
    /// than a copy — see ``TrailMatcherGraphIndex/init(graph:network:)``.
    private struct BuiltIndex {
        let graph: TrailGraph
        var value: TrailMatcherGraphIndex
    }

    /// Where a coordinate lands on the nearest mapped path.
    ///
    /// Not `private`: the routing below is a `private extension`, whose
    /// members are `fileprivate`, and Swift refuses a `fileprivate` method
    /// that takes a `private` type.
    struct SnapPoint {
        let edgeIndex: Int
        let coordinate: CLLocationCoordinate2D
        /// How far along its edge the projection sits, from the edge's
        /// `fromNodeID`.
        let offsetMeters: Double
    }

    /// A settled answer, and its ground as the downloads held it when the
    /// answer was asked for — see ``ground(of:)``.
    private struct Settled: Sendable {
        let route: TrailLegRoute
        let ground: [TrailGraphRegion: Date]
    }

    private let provider: any TrailGraphProviding
    /// Asked when the graph has no answer — see ``route(_:)``.
    private let fallback: (any TrailLegRouting)?
    /// Bounded, because this router lives as long as the app — see
    /// ``TrailLegAnswerCache``.
    private var cache = TrailLegAnswerCache<Settled>()
    private var index: BuiltIndex?
    /// How many indexes this router has built.
    ///
    /// A test seam, as ``OverpassTrailGraphProvider/waiterCount(for:)`` is:
    /// reusing the index is the whole of what keeping one is for, and it is
    /// otherwise unobservable. Nothing in the app reads it.
    private(set) var indexBuildCount = 0

    /// - Parameter fallback: Apple Maps walking directions, asked for a leg
    ///   the trail graph could not route. `nil` in a suite about the graph.
    init(provider: any TrailGraphProviding, fallback: (any TrailLegRouting)? = nil) {
        self.provider = provider
        self.fallback = fallback
    }

    /// The graph's answer, or Apple Maps' walking route when the graph has
    /// none and Apple does.
    ///
    /// The graph goes first because it knows the mountain: Apple's walking
    /// network is roads and town footpaths, and above the valley it has
    /// nothing a hiker would call a route. Apple goes second because a
    /// straight line through a village is worse than its pavement — a
    /// corner of the graph with a way missing, or an Overpass that is busy,
    /// should not cost the hiker the route every map app would have drawn.
    ///
    /// An Apple answer is timed at the hiking pace like every other hiking
    /// leg, so one leg of a walk is not quoted at Apple's walking speed and
    /// the next at ours. It is cached only when both questions were settled:
    /// a refusal is never cached, see the file header, and neither is an
    /// Apple failure the leg could be asked about again. What is not cached
    /// is drawn as a failure too, so the drawing keeps its *Retry*, unless
    /// Apple drew a way beside a refused graph: that way is drawn, and the
    /// drawing keeps it as it would any other — see ``combining(_:with:)``.
    ///
    /// A cached answer is handed back only while its ground is as it was
    /// when the answer was asked for — see the file header.
    func route(_ ends: TrailLegEnds) async -> TrailLegRoute? {
        // Read before the provider is asked, so an area that comes down
        // while it is being asked leaves this answer to be asked again: the
        // graph it is worked out over may be the one from before.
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

    /// When an area holding each region of the leg's corridor came onto the
    /// device, for the regions one holds: what a settled answer is kept
    /// beside, and asked again once it differs.
    ///
    /// The corridor's regions are the ones the provider is asked about, so
    /// a download anywhere else leaves the answer standing. Synchronous and
    /// cheap, read from the downloads' directories, because it is asked on
    /// every question, the ones the cache answers included.
    private func ground(of ends: TrailLegEnds) -> [TrailGraphRegion: Date] {
        let regions = Set(Self.corridor(along: ends).compactMap { provider.region(containing: $0) })
        return regions.reduce(into: [:]) { arrivals, region in
            arrivals[region] = provider.downloadArrival(of: region)
        }
    }

    /// What the trail graph says about `ends`, cached by nobody, or `nil`
    /// when the question was cancelled.
    private func graphRoute(_ ends: TrailLegEnds) async -> TrailLegRoute? {
        guard ends.straightDistanceMeters <= Self.maximumLegMeters, Self.corridorFitsOneFetch(ends) else {
            return .straight(along: ends, .unmapped(.tooFarApart))
        }
        do {
            let assembled = try await graph(covering: Self.corridor(along: ends))
            try Task.checkCancellation()
            let route = if let graph = assembled.graph, !graph.isEmpty {
                resolve(ends, over: graph)
            } else {
                TrailLegRoute.straight(along: ends, .unmapped(.noPathBetween))
            }
            // What the regions that arrived could not join, the one that did
            // not may: its failure is the answer, so *Retry* can ask again.
            if route.snap != .snapped, let failure = assembled.failure { throw failure }
            return route
        } catch {
            // A cancelled leg is not a degraded one. The draft changed under
            // the question — a point went down, or the maker closed — and
            // drawing *OpenStreetMap unavailable* on a line nobody is waiting
            // for would be a warning about the hiker's own pan.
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
    /// hands it straight back.
    ///
    /// Only the settled ones: a refusal never reaches here. See the file
    /// header.
    private func settling(
        _ route: TrailLegRoute,
        for ends: TrailLegEnds,
        over ground: [TrailGraphRegion: Date]
    ) -> TrailLegRoute {
        cache.store(Settled(route: route, ground: ground), for: ends)
        return route
    }

    /// The graph covering one leg's corridor, downloading whatever it crosses
    /// that is not cached yet, and the first region it could not fetch.
    ///
    /// The provider skips a region it could not fetch rather than abandoning
    /// the rest, so a leg spanning two can be handed half a graph. Half a
    /// graph that joins the ends is a path, and is drawn. Half a graph that
    /// does not is no answer about the half that is missing, and
    /// ``graphRoute(_:)`` reports the region's failure instead of
    /// ``TrailLegGap/noPathBetween`` — which a drawing would keep, with no
    /// *Retry* to ask again once the region could be fetched.
    private func graph(
        covering corridor: [CLLocationCoordinate2D]
    ) async throws -> AssembledTrailGraph {
        try await provider.assembledGraph(covering: corridor)
    }

    /// The points a leg's graph has to cover: its two ends, and a point in
    /// every region the straight line between them runs through on the way,
    /// however briefly — a leg of a kilometre that clips a third region at
    /// its corner may have its path there.
    ///
    /// ``TrailGraphCorridor`` walks those regions, for the stretches a
    /// recording lost its fixes across too — the same geometry problem with a
    /// different cause. Capped as the provider caps what one route fetches,
    /// which ``corridorFitsOneFetch(_:)`` has already held the leg to.
    private static func corridor(along ends: TrailLegEnds) -> [CLLocationCoordinate2D] {
        [ends.startCoordinate]
            + TrailGraphCorridor.regionCenters(
                between: ends.startCoordinate,
                and: ends.endCoordinate,
                limit: OverpassTrailGraphProvider.maximumPrefetchRegions
            )
            + [ends.endCoordinate]
    }

    /// Whether the regions a leg's corridor names, its ends' own counted,
    /// are no more than the provider fetches for one route.
    ///
    /// A leg no longer than ``maximumLegMeters`` names more only beyond 82°
    /// of latitude, where a region is under 1.4 km across, and there it is
    /// too far apart rather than routed over the regions that fit: the
    /// provider fetches the first it is handed and skips the rest, the end's
    /// own among them, and the maker would keep *no mapped path here* about
    /// ground nobody fetched.
    private static func corridorFitsOneFetch(_ ends: TrailLegEnds) -> Bool {
        !TrailGraphCorridor.runsThroughMoreRegions(
            than: OverpassTrailGraphProvider.maximumPrefetchRegions,
            from: ends.startCoordinate,
            to: ends.endCoordinate
        )
    }

    /// Routes `ends` over `graph`, reusing the built index when it was built
    /// over this same graph — see ``BuiltIndex``.
    private func resolve(_ ends: TrailLegEnds, over graph: TrailGraph) -> TrailLegRoute {
        var built: TrailMatcherGraphIndex
        if let index, index.graph == graph {
            built = index.value
        } else {
            built = TrailMatcherGraphIndex(graph: graph, network: .walking)
            indexBuildCount += 1
        }
        let route = Self.route(ends, using: &built)
        index = BuiltIndex(graph: graph, value: built)
        return route
    }
}

// MARK: - The routing itself

// `nonisolated` on the extension rather than on its members, the rule the
// repository instructions state: with `SWIFT_DEFAULT_ACTOR_ISOLATION =
// MainActor` an unannotated extension is a main-actor context, and Dijkstra
// over a tile's worth of edges is the last thing that belongs on the main
// thread. Static because none of it touches the actor's state — the index is
// handed in `inout` so its own shortest-path cache is kept.
nonisolated private extension OverpassTrailLegRouter {
    /// A graph answer worth a second opinion: no path joined the ends, or
    /// Overpass could not be asked. Too far apart is not one — Apple would
    /// route it, but the leg would still be a day's walk with no shape.
    static func asksFallback(_ route: TrailLegRoute) -> Bool {
        switch route.snap {
        case .unmapped(.noPathBetween), .refused: true
        default: false
        }
    }

    /// An Apple answer that draws a way rather than a straight line —
    /// including one that stops short of a stop, which says so beside it.
    static func followsAWay(_ route: TrailLegRoute) -> Bool {
        route.snap == .snapped || route.snap == .unmapped(.endpointOffNetwork)
    }

    /// What a leg the graph could not route is drawn as, once Apple has been
    /// asked about it too.
    ///
    /// Apple's way when it found one. Otherwise whichever of the two answers
    /// could still change, so a leg nobody could fully check keeps its
    /// *Retry*: the graph's refusal, or Apple's failure beside the graph's
    /// settled gap. Only when both are settled is the graph's gap the answer —
    /// the one ``TrailLegMemo`` keeps for the rest of the drawing.
    static func combining(_ own: TrailLegRoute, with other: TrailLegRoute) -> TrailLegRoute {
        if followsAWay(other) { return atHikingPace(other) }
        return own.snap.isRetryable || !other.snap.isRetryable ? own : other
    }

    /// `route` without Apple's travel times, so ``TrailDraft`` times it at
    /// ``TrailTravelMode/hiking``'s pace.
    static func atHikingPace(_ route: TrailLegRoute) -> TrailLegRoute {
        var paced = route
        paced.travelTime = nil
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
        // Both ends on one edge: the edge itself is the way, and there is
        // nothing to offer beside it.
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
                // Measured along the drawn shape rather than reported by the
                // router, so the number in the header is the length of the
                // line on the screen.
                distanceMeters: RouteGeometry.lengthMeters(of: shape)
            )
        }
        return TrailLegRoute(
            coordinates: paths[0].coordinates,
            distanceMeters: paths[0].distanceMeters,
            snap: .snapped,
            alternatives: Array(paths.dropFirst())
        )
    }

    /// The whole drawn shape of a snapped leg through `path`, or along the one
    /// edge both ends snapped onto when there is no path.
    ///
    /// **It starts and ends at the waypoints, not at their projections.** A
    /// tapped point stays where it was tapped: moving it onto the path would
    /// be the app putting down a point the hiker did not, and turning
    /// snapping off again could not put it back. What that costs is a short
    /// connector at either end — at most ``snapRadiusMeters`` of it, and
    /// nothing at all when the tap landed on the line, which is the usual
    /// case.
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
        return TrailMatcher.deduplicated(shape)
    }

    /// A way through the graph, and what it costs end to end — the node path
    /// plus the stretch of snapped edge at either end.
    struct FoundPath {
        let path: TrailMatcherGraphIndex.NodePath
        let total: Double
    }

    /// The cheapest way through the graph between the two edges the ends
    /// snapped onto, avoiding `banned` edges and costing no more than
    /// `ceiling` end to end.
    ///
    /// Four combinations, because either end of either edge can be the one
    /// the route leaves through — the same enumeration
    /// ``TrailMatcherGraphIndex/transition(from:to:parameters:)`` makes for a
    /// recording's transitions, and for the same reason: an edge is a segment
    /// between two nodes, and a point part-way along it can be left in either
    /// direction.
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

    /// How far a leg may wander before it is not the leg the hiker drew.
    ///
    /// In the walking index's cost rather than in metres, which makes it
    /// stricter on roads than on paths — a leg that would have to follow a
    /// main road for most of its length is one Apple Maps answers better.
    static func budget(along ends: TrailLegEnds) -> Double {
        min(
            maximumLegMeters,
            ends.straightDistanceMeters * maximumDetourFactor + minimumDetourAllowanceMeters
        )
    }

    /// Up to ``maximumAlternatives`` other ways between the same two snapped
    /// points, each genuinely different from what is already on offer.
    ///
    /// Not Yen's k-shortest paths, which ``TrailMatcherGraphIndex`` also
    /// offers: on a path network the second- and third-shortest are the
    /// shortest with one corner cut differently, which is not a choice anyone
    /// would tap. Each round bans the **middle half** of every path found so
    /// far and asks again, so what comes back has to leave the others somewhere
    /// in the middle and rejoin them — a different valley, the other side of a
    /// lake. What shares more than ``maximumSharedFraction`` of its length with
    /// one already found, or costs more than ``maximumAlternativeStretch``
    /// times the best end to end, is not offered.
    ///
    /// Asked through the same four combinations the best path is, because the
    /// best may leave its snapped edge through an interior node an alternative
    /// has no use for.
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

    /// The edges that reach into the middle half of `path`'s length — every
    /// one of them, however short the path, so a path of one or two edges
    /// still has something to be different from.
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
    /// reaching each of them costs — in the index's own units, so a stretch
    /// of road costs what it would anywhere else on the route.
    static func endpoints(
        of point: SnapPoint,
        in index: TrailMatcherGraphIndex
    ) -> [TrailMatcherGraphIndex.Endpoint] {
        index.endpoints(ofEdge: point.edgeIndex, atOffset: point.offsetMeters, weighted: true)
    }

    /// The nearest mapped path to `coordinate`, or `nil` when nothing is
    /// within ``snapRadiusMeters`` of it.
    ///
    /// Goes through the index's own spatial grid rather than scanning every
    /// edge, which is the whole reason that grid exists: a z12 tile of Alpine
    /// mapping is thousands of segments, and this runs once per leg end.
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
