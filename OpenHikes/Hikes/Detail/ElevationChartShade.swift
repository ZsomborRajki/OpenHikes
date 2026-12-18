//
//  ElevationChartShade.swift
//  OpenHikes
//
//  The elevation graph in the map line's colours.
//
//  With *Color By* on, the map draws the selected hike's line stretch by
//  stretch on the ``RouteShade`` scale (``RouteShading``). The graph draws
//  its profile in the same colours over the same stretches, so the red on the
//  graph is the red on the map, and a hiker finds a climb on one by looking
//  at the other, without scrubbing along the graph for it.
//
//  Nothing is measured here. The stretches are the map's own, each with how
//  far along the route it runs, which is the graph's x-axis. This file turns
//  them into the bands the graph's gradient is built from.
//

import Foundation

/// One stretch of the profile drawn in a colour of the map's scale.
nonisolated struct ElevationChartShade: Equatable, Sendable {
    /// Where along the route it runs, in metres from the start.
    let meters: ClosedRange<Double>
    let shade: RouteShade
}

nonisolated extension ElevationChartShade {
    /// One band of the graph's width.
    struct Band: Equatable, Sendable {
        /// The share of the width it covers, each end between 0 and 1.
        let fractions: ClosedRange<Double>
        /// The step of the scale it is drawn in, or `nil` for the hike's own
        /// colour: a stretch nothing was measured along, as the map leaves
        /// one in the line's colour.
        let shade: RouteShade?
        /// Whether it is drawn in no colour at all: a stretch of the trail
        /// one walk left out — see ``ElevationChartCoverage``.
        var isMuted = false
    }

    /// `shades` as bands across a graph `totalMeters` wide, in order and
    /// with no gap between them, or none when there is nothing to colour.
    ///
    /// The stretches come in route order and meet end to end where they
    /// meet. They are held to that here, and not trusted to it: they were
    /// measured along the line the map read, and for a moment after an edit
    /// the graph is still drawn from the line before it. A stretch that
    /// reaches back over the one before it starts where that one ends, one
    /// that runs past the end of the graph stops there, and one left with no
    /// width is dropped.
    static func bands(of shades: [Self], over totalMeters: Double) -> [Band] {
        guard totalMeters > 0 else { return [] }
        var bands: [Band] = []
        var reached = 0.0
        for shade in shades {
            let start = min(max(shade.meters.lowerBound / totalMeters, reached), 1)
            let end = min(max(shade.meters.upperBound / totalMeters, start), 1)
            guard end > start else { continue }
            if start > reached {
                bands.append(Band(fractions: reached...start, shade: nil))
            }
            bands.append(Band(fractions: start...end, shade: shade.shade))
            reached = end
        }
        guard !bands.isEmpty else { return [] }
        if reached < 1 {
            bands.append(Band(fractions: reached...1, shade: nil))
        }
        return bands
    }
}

extension RouteShading {
    /// The stretches the map colours along `hikeID`'s line as it is now, for
    /// the graph to draw in the same colours, or none: for another hike than
    /// the one the map follows, with *Color By* off, and from the first write
    /// to the line until it has been measured again.
    ///
    /// Reads ``revision``, which is the one thing here Observation tracks, so
    /// a view that asks is drawn again when the answer changes.
    func chartShades(for hikeID: UUID) -> [ElevationChartShade] {
        _ = revision
        guard self.hikeID == hikeID, describesCurrentLine else { return [] }
        return stretches.map { ElevationChartShade(meters: $0.meters, shade: $0.shade) }
    }
}
