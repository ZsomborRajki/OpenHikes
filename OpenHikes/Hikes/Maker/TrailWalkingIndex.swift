//
//  TrailWalkingIndex.swift
//  OpenHikes
//
//  The walking index over the trail graph the maker last read, kept for the
//  next question: consecutive legs of one walk are in one area, and a line is
//  drawn beside the last one.
//
//  Keyed on the graph rather than on the regions it covers, because the same
//  regions answer with a different graph once one that was missing arrives,
//  or one that expired is fetched again. Comparing costs next to nothing
//  beside what each question already pays: the provider hands back the graph
//  it keeps for a line in one region, whose storage this shares, so the
//  arrays compare by identity; a line across several is a graph the provider
//  has just merged and sorted, and one pass comparing it is cheaper than that
//  merge, let alone an index build.
//
//  Keeping the graph costs its nodes and no more: the index holds the graph's
//  own array of edges rather than a copy — see
//  ``TrailMatcherGraphIndex/init(graph:network:)``.
//

import Foundation

/// One ``TrailMatcherGraphIndex`` over trails and roads, built again only
/// when the graph differs.
///
/// A value, so each actor that routes over one keeps its own.
nonisolated struct TrailWalkingIndex {
    private struct Built {
        let graph: TrailGraph
        var index: TrailMatcherGraphIndex
    }

    private var built: Built?
    /// How many indexes this has built. Read by suites alone: reusing the
    /// index is the whole of what keeping one is for, and it is otherwise
    /// unobservable.
    private(set) var buildCount = 0

    /// Asks `body` of the index over `graph`, and keeps the index with the
    /// paths it found on the way.
    mutating func withIndex<Answer>(
        of graph: TrailGraph,
        _ body: (inout TrailMatcherGraphIndex) -> Answer
    ) -> Answer {
        // Taken out rather than read: an index held here as well while `body`
        // adds to its path cache would have that cache copied whole.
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
