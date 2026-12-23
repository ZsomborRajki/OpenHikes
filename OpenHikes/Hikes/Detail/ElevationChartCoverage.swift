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

    /// The coverage as bands across a graph `totalMeters` wide: a covered
    /// stretch in the hike's own colour, and what lies between two, before
    /// the first and after the last, muted.
    ///
    /// Put in order here, which
    /// ``ElevationChartShade/bands(of:gap:over:)`` expects of its caller.
    func bands(over totalMeters: Double) -> [ElevationChartShade.Band] {
        ElevationChartShade.bands(
            of: ranges.sorted { $0.lowerBound < $1.lowerBound }.map { ($0, .tint) },
            gap: .muted,
            over: totalMeters
        )
    }
}
