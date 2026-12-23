//
//  ElevationChartCoverage.swift
//  OpenHikes
//
//  The elevation graph of a trail one walk covered part of: what was hiked in
//  the hike's colour, and the rest in none.
//
//  The stretches are the walk's own (``HikeWalk/coverage``). This turns them
//  into the graph's bands, as ``ElevationChartShade`` does for the map's
//  colours. A graph is drawn in one or the other.
//

import Foundation

nonisolated struct ElevationChartCoverage: Equatable, Sendable {
    /// In metres from the start of the route. Empty draws the whole profile as
    /// left out, as for a trail edited since the walk: its stretches were
    /// measured along another line.
    let ranges: [ClosedRange<Double>]

    /// For the graph's spoken value.
    func covers(_ meters: Double) -> Bool {
        ranges.contains { $0.contains(meters) }
    }

    /// A covered stretch in the hike's own colour, and everything else muted.
    /// Put in order here, which ``ElevationChartShade/bands(of:gap:over:)``
    /// expects.
    func bands(over totalMeters: Double) -> [ElevationChartShade.Band] {
        ElevationChartShade.bands(
            of: ranges.sorted { $0.lowerBound < $1.lowerBound }.map { ($0, .tint) },
            gap: .muted,
            over: totalMeters
        )
    }
}
