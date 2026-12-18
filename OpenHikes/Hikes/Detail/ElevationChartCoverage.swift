//
//  ElevationChartCoverage.swift
//  OpenHikes
//
//  The elevation graph of a trail one walk covered part of.
//
//  A walk's summary draws the trail's profile, as the hike's own screen does,
//  and says on it which of the trail was hiked: those stretches in the hike's
//  colour and the rest in none. It is the bar the summary used to draw under
//  its percentage, laid along the profile, so a stretch left out is seen for
//  the climb it was.
//
//  The stretches are the walk's own (``HikeWalk/coverage``), in metres from
//  the start of the route, which is the graph's x-axis. This file turns them
//  into the bands the graph's gradient is built from, as
//  ``ElevationChartShade`` does for the map's colours. A graph is drawn in
//  one or the other: a summary's colours say what was hiked, and nothing
//  about the ground.
//

import Foundation

/// The stretches of the route a walk covered, for the graph to tell from
/// the rest.
nonisolated struct ElevationChartCoverage: Equatable, Sendable {
    /// In metres from the start of the route. None draws the whole profile
    /// as left out, which is what a walk says of a trail edited since: its
    /// stretches were measured along another line.
    let ranges: [ClosedRange<Double>]

    /// Whether the walk covered the point `meters` along the route, which
    /// the graph says in colour and its spoken value in words.
    func covers(_ meters: Double) -> Bool {
        ranges.contains { $0.contains(meters) }
    }

    /// The coverage as bands across a graph `totalMeters` wide, in order and
    /// with no gap between them: a covered stretch in the hike's own colour,
    /// and what lies between two, before the first and after the last,
    /// muted.
    ///
    /// The ranges are held to the graph here, as
    /// ``ElevationChartShade/bands(of:over:)`` holds the map's stretches: put
    /// in order, one that reaches back over the one before it starts where
    /// that one ends, one that runs past the end of the graph stops there,
    /// and one left with no width is dropped. Two that meet are one band, so
    /// the gradient has no stop where nothing changes.
    func bands(over totalMeters: Double) -> [ElevationChartShade.Band] {
        guard totalMeters > 0 else { return [] }
        var bands: [ElevationChartShade.Band] = []
        var reached = 0.0
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let start = min(max(range.lowerBound / totalMeters, reached), 1)
            let end = min(max(range.upperBound / totalMeters, start), 1)
            guard end > start else { continue }
            if start > reached {
                bands.append(ElevationChartShade.Band(fractions: reached...start, shade: nil, isMuted: true))
            }
            if let last = bands.last, !last.isMuted, last.fractions.upperBound == start {
                bands[bands.count - 1] = ElevationChartShade.Band(
                    fractions: last.fractions.lowerBound...end,
                    shade: nil
                )
            } else {
                bands.append(ElevationChartShade.Band(fractions: start...end, shade: nil))
            }
            reached = end
        }
        if reached < 1 {
            bands.append(ElevationChartShade.Band(fractions: reached...1, shade: nil, isMuted: true))
        }
        return bands
    }
}
