//
//  CircularSpan.swift
//  OpenHikesShared
//
//  The narrowest arc of a circle that holds every one of some positions on
//  it. `TileBoundingBox` measures a route with it in degrees and
//  `TrailBasemap` in unit Mercator x, so the two cannot disagree about which
//  way round a route crosses the antimeridian.
//

import Foundation

/// The arc is the complement of the widest gap between neighboring positions,
/// including the gap from the last back round to the first. When gaps are
/// equal that one wins, and after it the one furthest west, so the same
/// positions always give the same arc.
public struct CircularSpan: Equatable, Sendable {
    /// Always one of the positions given, so it carries no rounding.
    public let start: Double
    /// How far the arc runs from ``start``, in `0..<period`.
    ///
    /// Measured between the arc's own two ends, not as `period` less the widest
    /// gap: that sum rounds, and left `start + length` an ulp short of the last
    /// position. A route whose east end lies on a tile column's west edge would
    /// lose the column.
    public let length: Double

    /// `nil` for no positions.
    ///
    /// - Parameters:
    ///   - positions: values inside one turn of the circle, such as longitudes
    ///     in `-180...180`.
    ///   - period: the circle's circumference in the same unit.
    public init?(enclosing positions: [Double], period: Double) {
        let sorted = positions.sorted()
        guard let first = sorted.first, let last = sorted.last else { return nil }

        var widestGap = first + period - last
        var arcStart = first
        var arcEnd = last
        for (west, east) in zip(sorted, sorted.dropFirst()) where east - west > widestGap {
            widestGap = east - west
            arcStart = east
            arcEnd = west
        }
        start = arcStart
        // The gap is only compared, never subtracted: see `length`.
        length = arcEnd >= arcStart ? arcEnd - arcStart : arcEnd + period - arcStart
    }
}
