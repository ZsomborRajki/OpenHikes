//
//  HikeTrailAnalysis.swift
//  OpenHikes
//
//  Gets what OpenStreetMap knows about a route, its surfaces and its SAC
//  grades, from a single trail graph. It runs unprompted when a hike is
//  opened, so it is quiet: what it cannot answer is `nil`, and its section
//  stays hidden.
//

import CoreLocation
import Foundation
import OpenHikesData

/// Either half is `nil` when it could not be measured.
nonisolated struct HikeTrailBreakdowns: Equatable, Sendable {
    let surface: TrailSurfaceBreakdown?
    let difficulty: TrailDifficultyBreakdown?

    static let empty = Self(surface: nil, difficulty: nil)

    var isEmpty: Bool { surface == nil && difficulty == nil }
}

nonisolated enum HikeTrailAnalysis {
    /// Both breakdowns for `route`, from one graph and one walk over it.
    ///
    /// Never throws: a failed download, an unmapped region and a canceled task
    /// all come back as ``HikeTrailBreakdowns/empty``. The caller tells the
    /// last apart with `Task.isCancelled` before writing anything to the store.
    ///
    /// One region that failed is enough, whatever the others hold: the answer
    /// is stored for good, and would call ground nobody read unmapped. Regions
    /// past the network's budget are missing without a failure, and measured
    /// as unmapped, or so long a line would never have an answer.
    @concurrent
    static func breakdowns(
        route: [RouteCoordinate],
        provider: any TrailGraphProviding
    ) async -> HikeTrailBreakdowns {
        assertOffMainThread("Hike trail analysis must stay off the main thread")
        guard route.count > 1 else { return .empty }
        let coordinates = TrailGraphCorridor.coordinates(along: route, for: provider)
        guard let assembled = try? await provider.assembledGraph(covering: coordinates),
              assembled.failure == nil,
              let graph = assembled.graph, !graph.isEmpty else { return .empty }
        guard let measured = try? await TrailBreakdownAnalyzer.surfaceAndDifficulty(
            route: route,
            graph: graph
        ) else { return .empty }
        return HikeTrailBreakdowns(
            surface: measured.surface.isEmpty ? nil : measured.surface,
            difficulty: measured.difficulty.isEmpty ? nil : measured.difficulty
        )
    }

    /// Every graded stretch of `route`, in order, for the map to color the line
    /// by. A stretch without a grade is left out: the map draws nothing over
    /// the hike's own color there.
    ///
    /// The colors are taken on every selection and the section's figures are
    /// stored once (``Hike/surfaceMetersByCategory``), so newer tagging can set
    /// the two apart.
    ///
    /// `downloading: false` measures against whatever the cache holds and never
    /// asks Overpass. The trail maker asks that way after every leg, and a part
    /// of the line in a region nobody downloaded is then ungraded.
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

    /// The route's graph, or, when `downloading` is false, whatever of it is
    /// cached. Over every region a walked leg runs through, because the
    /// analyzer measures each leg along its length
    /// (`TrailGraphCorridor+Line.swift`).
    private static func graph(
        covering route: [RouteCoordinate],
        provider: any TrailGraphProviding,
        downloading: Bool
    ) async -> TrailGraph? {
        let coordinates = TrailGraphCorridor.coordinates(along: route, for: provider)
        let graph = if downloading {
            try? await provider.graph(covering: coordinates)
        } else {
            try? await provider.cachedGraph(covering: coordinates)
        }
        return graph?.isEmpty == false ? graph : nil
    }
}
