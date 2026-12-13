//
//  HikeTrailAnalysis.swift
//  OpenHikes
//
//  Gets what OpenStreetMap knows about a route — its surfaces and its SAC
//  difficulty grades — from a single trail graph.
//
//  This runs unprompted the first time a hike is opened, which is why it is
//  deliberately quiet: anything it cannot answer comes back as `nil`, and the
//  sections that read it stay hidden rather than putting an Overpass outage,
//  an aeroplane-mode failure, or an unmapped valley in front of someone who
//  only wanted to look at their walk.
//

import CoreLocation
import Foundation
import OpenHikesData

/// Everything one pass over the trail graph can say about a route. Either
/// half is `nil` when it could not be measured.
nonisolated struct HikeTrailBreakdowns: Equatable, Sendable {
    let surface: TrailSurfaceBreakdown?
    let difficulty: TrailDifficultyBreakdown?

    static let empty = Self(surface: nil, difficulty: nil)

    var isEmpty: Bool { surface == nil && difficulty == nil }
}

nonisolated enum HikeTrailAnalysis {
    /// Both breakdowns for `route`, measured from one graph.
    ///
    /// Surface and difficulty read different tags off the same ways, so they
    /// share the fetch rather than each paying for their own — one round of
    /// Overpass requests, and one decode of the cached regions behind them —
    /// and the walk over it: one index of the graph, and one way picked per
    /// sample, read for both tags.
    ///
    /// Never throws. A failed download, a region OpenStreetMap has nothing in,
    /// and a view torn down mid-analysis all come back as
    /// ``HikeTrailBreakdowns/empty``; the caller tells the last of those apart
    /// with `Task.isCancelled` before writing anything to the store.
    @concurrent
    static func breakdowns(
        route: [RouteCoordinate],
        provider: any TrailGraphProviding
    ) async -> HikeTrailBreakdowns {
        assertOffMainThread("Hike trail analysis must stay off the main thread")
        guard route.count > 1 else { return .empty }
        guard let graph = await graph(covering: route, provider: provider) else { return .empty }
        guard let measured = try? await TrailBreakdownAnalyzer.surfaceAndDifficulty(
            route: route,
            graph: graph
        ) else { return .empty }
        return HikeTrailBreakdowns(
            surface: measured.surface.isEmpty ? nil : measured.surface,
            difficulty: measured.difficulty.isEmpty ? nil : measured.difficulty
        )
    }

    /// Every graded stretch of `route`, in order, for the map to colour the
    /// line by — see ``RouteShading``.
    ///
    /// Only the surveyed grades: a stretch OSM has no grade for, or no way
    /// under at all, is left out rather than returned as `unknown`, because
    /// what the map does with one is draw nothing over the hike's own colour.
    ///
    /// The same graph, fetched the same way, as ``breakdowns(route:provider:)``,
    /// so the colours on the line and the percentages under the Difficulty
    /// heading are one measurement when both are taken from one graph. Only
    /// the colours are taken on every selection, though: the section's
    /// figures are stored once and kept (see ``Hike/surfaceMetersByCategory``),
    /// so a change to the analyzer, or newer tagging once the cached graph
    /// refreshes, can set the two apart. The provider shares an in-flight
    /// fetch, so the detail screen asking for its breakdown at the same moment
    /// costs one round of Overpass requests, not two. Quiet on failure for the
    /// same reason that is: an empty answer draws the line as it always was.
    ///
    /// `downloading: false` measures against whatever the cache holds, and
    /// never asks Overpass. The trail maker asks that way, after every leg
    /// lands: a snapped line runs through regions its own routing has just
    /// downloaded, and nothing on a line that is still being drawn is worth
    /// another Overpass request. Part of the line can fall in a region nobody
    /// downloaded — a leg Overpass refused, or one Apple's directions took
    /// off the straight line between its ends — and that part is ungraded
    /// rather than the whole line, which is honest here because an ungraded
    /// stretch is dropped, not counted.
    @concurrent
    static func difficultyRuns(
        route: [RouteCoordinate],
        provider: any TrailGraphProviding,
        downloading: Bool = true
    ) async -> [TrailCategoryRun<TrailDifficulty>] {
        assertOffMainThread("Hike trail analysis must stay off the main thread")
        guard route.count > 1 else { return [] }
        guard let graph = await graph(covering: route, provider: provider, downloading: downloading) else {
            return []
        }
        let runs = try? await TrailBreakdownAnalyzer.runs(
            of: TrailDifficulty.self,
            route: route,
            graph: graph
        )
        return (runs ?? []).filter(\.category.isSurveyed)
    }

    /// The cached graph when it already covers the whole route, and a
    /// downloaded one otherwise — or, when `downloading` is false, whatever
    /// of it is cached.
    ///
    /// The completeness check is what keeps the free case honest.
    /// ``TrailGraphProviding/cachedGraph(covering:)`` merges whatever happens
    /// to be on disk, and a region that was never downloaded is
    /// indistinguishable from a region with no trails in it — measuring
    /// against a partial graph would report the former as unmapped trail,
    /// which is a wrong number rather than a missing one. Colouring is the
    /// exception ``difficultyRuns(route:provider:downloading:)`` explains.
    ///
    /// Over every region a walked leg runs through, not only those the
    /// route's points are in, because the analyzer measures every walked leg
    /// along its length, however long, and a sparse route's leg runs through
    /// regions it keeps no point in (`TrailGraphCorridor+Line.swift`).
    private static func graph(
        covering route: [RouteCoordinate],
        provider: any TrailGraphProviding,
        downloading: Bool = true
    ) async -> TrailGraph? {
        let coordinates = TrailGraphCorridor.coordinates(along: route, for: provider)
        guard downloading else {
            guard let cached = try? await provider.cachedGraph(covering: coordinates), !cached.isEmpty else {
                return nil
            }
            return cached
        }
        if await provider.hasCompleteCachedGraph(covering: coordinates),
           let cached = try? await provider.cachedGraph(covering: coordinates),
           !cached.isEmpty { return cached }
        guard let downloaded = try? await provider.graph(covering: coordinates),
              !downloaded.isEmpty
        else { return nil }
        return downloaded
    }
}
