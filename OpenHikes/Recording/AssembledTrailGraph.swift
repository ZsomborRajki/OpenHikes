//
//  AssembledTrailGraph.swift
//  OpenHikes
//

import Foundation

/// A route's graph as ``TrailGraphProviding/assembledGraph(covering:)``
/// assembled it, and whether a region it crosses could not be fetched.
nonisolated struct AssembledTrailGraph: Sendable {
    /// Every region that could be read, merged, or `nil` when none could.
    let graph: TrailGraph?
    /// The first region fetch that failed, or `nil` when none did. Beside a
    /// graph, it means the graph may lack that region or hold only an expired
    /// copy of it.
    let failure: (any Error)?
    /// The regions the route crosses that a later read could add: each one
    /// whose fetch failed, and each one past
    /// ``TrailGraphProviding/maximumPrefetchRegions`` that no download holds
    /// and the cache has no current copy of.
    ///
    /// Past ``TrailGraphProviding/maximumAssembledRegions`` nothing is read,
    /// ever, so none of those is named.
    let missingRegions: Set<TrailGraphRegion>

    /// Whether the graph may lack ground a later read could add.
    var isPartial: Bool { !missingRegions.isEmpty }

    /// Whatever could be assembled, and the first failure thrown only when
    /// nothing could.
    func graphUnlessNothingCouldBeRead() throws -> TrailGraph? {
        if graph == nil, let failure { throw failure }
        return graph
    }
}
