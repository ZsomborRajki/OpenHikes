//
//  ElevationChartShade.swift
//  OpenHikes
//
//  The elevation graph in the map line's colours. With *Color By* on, the graph
//  draws its profile over the map's own stretches (``RouteShading``) in the
//  map's own colours, so a climb found on one is found on the other. Nothing is
//  measured here.
//

import Foundation

/// One stretch of the profile drawn in a colour of the map's scale.
nonisolated struct ElevationChartShade: Equatable, Sendable {
    /// Where along the route it runs, in metres from the start.
    let meters: ClosedRange<Double>
    let shade: RouteShade
}

nonisolated extension ElevationChartShade {
    /// What a band is drawn in.
    enum Fill: Equatable, Sendable {
        /// A step of the map's scale.
        case shade(RouteShade)
        /// The hike's own colour: among the map's, a stretch nothing was
        /// measured along.
        case tint
        /// No colour: a stretch one walk left out. See
        /// ``ElevationChartCoverage``.
        case muted
    }

    /// One band of the graph's width.
    struct Band: Equatable, Sendable {
        /// The share of the width it covers, each end between 0 and 1.
        let fractions: ClosedRange<Double>
        let fill: Fill
    }

    /// `stretches`, in route order, as bands across a graph `totalMeters`
    /// wide, with `gap` between them.
    ///
    /// Held to the graph and not trusted to it: just after an edit the graph
    /// is still drawn from the line before. A stretch starts no earlier than
    /// the last one ended and stops at the graph's end, and one left with no
    /// width is dropped. Two that meet in one fill are one band.
    static func bands(
        of stretches: [(meters: ClosedRange<Double>, fill: Fill)],
        gap: Fill,
        over totalMeters: Double
    ) -> [Band] {
        guard totalMeters > 0 else { return [] }
        var bands: [Band] = []
        var reached = 0.0
        func reach(_ end: Double, in fill: Fill) {
            guard end > reached else { return }
            let start = bands.last?.fill == fill ? bands.removeLast().fractions.lowerBound : reached
            bands.append(Band(fractions: start...end, fill: fill))
            reached = end
        }
        for stretch in stretches {
            let start = min(max(stretch.meters.lowerBound / totalMeters, reached), 1)
            let end = min(stretch.meters.upperBound / totalMeters, 1)
            guard end > start else { continue }
            reach(start, in: gap)
            reach(end, in: stretch.fill)
        }
        reach(1, in: gap)
        return bands
    }

    /// The map's `shades` as bands, with the hike's own colour between them, or
    /// none when there is nothing to colour.
    static func bands(of shades: [Self], over totalMeters: Double) -> [Band] {
        let bands = Self.bands(of: shades.map { ($0.meters, .shade($0.shade)) }, gap: .tint, over: totalMeters)
        return bands.contains { $0.fill != .tint } ? bands : []
    }
}

extension RouteShading {
    /// The stretches the map colours along `hikeID`'s line, or none: for a
    /// hike the map does not follow, with *Color By* off, and from a write to
    /// the line until it has been measured again.
    ///
    /// Reads ``revision``, the one thing here Observation tracks, so a view
    /// that asks is drawn again when the answer changes.
    func chartShades(for hikeID: UUID) -> [ElevationChartShade] {
        _ = revision
        guard self.hikeID == hikeID, describesCurrentLine else { return [] }
        return stretches.map { ElevationChartShade(meters: $0.meters, shade: $0.shade) }
    }
}
