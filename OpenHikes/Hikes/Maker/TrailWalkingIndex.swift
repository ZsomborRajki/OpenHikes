//
//  TrailWalkingIndex.swift
//  OpenHikes
//
//  The walking index over the trail graph the maker last read, kept for the
//  next question, because consecutive legs of one walk are in one area.
//
//  Keyed on the graph and not on the regions it covers, because the same
//  regions answer with a different graph once a missing one arrives. The
//  comparison is cheap: a provider hands back the graph it keeps for one
//  region, whose arrays compare by identity, and one pass over a merged graph
//  costs less than the merge. The index holds the graph's own array of edges,
//  not a copy (``TrailMatcherGraphIndex/init(graph:network:)``).
//

import Foundation

/// One ``TrailMatcherGraphIndex`` over trails and roads, built again only when
/// the graph differs. A value, so each actor that routes over one keeps its
/// own.
nonisolated struct TrailWalkingIndex {
    private struct Built {
        let graph: TrailGraph
        var index: TrailMatcherGraphIndex
    }

    private var built: Built?
    /// How many indexes this has built. For suites alone, because reusing one
    /// is otherwise unobservable.
    private(set) var buildCount = 0

    /// Asks `body` of the index over `graph`, and keeps the index with the
    /// paths it found on the way.
    mutating func withIndex<Answer>(
        of graph: TrailGraph,
        _ body: (inout TrailMatcherGraphIndex) -> Answer
    ) -> Answer {
        // Taken out and not read: an index held here as well while `body` adds
        // to its path cache would have that cache copied whole.
        var index = takeIndex(of: graph) ?? build(over: graph)
        defer { built = Built(graph: graph, index: index) }
        return body(&index)
    }

    private mutating func takeIndex(of graph: TrailGraph) -> TrailMatcherGraphIndex? {
        guard let kept = built.take(), kept.graph == graph else { return nil }
        return kept.index
    }

    private mutating func build(over graph: TrailGraph) -> TrailMatcherGraphIndex {
        buildCount += 1
        return TrailMatcherGraphIndex(graph: graph, network: .walking)
    }
}
