//
//  HikeDetailFigures.swift
//  OpenHikes
//
//  A hike's figures, each under its own name, so a screen can put each one
//  beside what it describes: the highest and the lowest point on the graph's
//  readout (``ElevationChartReadout``), when the hike was under its name
//  (``walkedText``), and the rest in ``grid`` and ``about``.
//
//  A figure must not be lost where the thing it describes is not drawn. A track
//  with one height has no graph, so its height stays in the grid.
//
//  The community preview draws every one of them: ``headline`` as the strip,
//  and ``details`` in one list under it.
//

import Foundation
import OpenHikesData

nonisolated struct HikeDetailFigures: Sendable {
    let distance: Stat
    /// The clock's duration, or, for a line with no clock, how long it takes
    /// to walk — see ``HikeDetailPreparation``.
    let time: Stat?
    let gain: Stat?
    let loss: Stat?
    let highest: Stat?
    let lowest: Stat?
    let overallSpeed: Stat?
    let movingSpeed: Stat?
    let maxSpeed: Stat?
    let trackPoints: Stat
    let inferredPath: Stat?
    let start: Stat?
    let end: Stat?
    /// From the line's first clocked point to its last, or `nil` for a line
    /// with no clock. A single moment for a line with one.
    let walked: ClosedRange<Date>?
    /// `nil` for a line with no shape to name: see ``RouteShape``.
    let shape: RouteShape?
    /// Whether the hike's graph is drawn: see
    /// ``ElevationChartView/draws(_:)``.
    let hasGraph: Bool

    /// How big the hike is: the strip beside the graph. Never empty, because
    /// every line has a distance.
    var headline: [Stat] { [distance, time, gain].compactMap(\.self) }

    /// Every figure ``headline`` leaves out, in the order a list reads them.
    /// Never empty, because every line has its track points.
    var details: [Stat] {
        [
            loss, highest, lowest, overallSpeed, movingSpeed, maxSpeed,
            trackPoints, inferredPath, start, end,
        ].compactMap(\.self)
    }

    /// The figures drawn nowhere else on the hike's screen, two to a row. The
    /// highest and the lowest point are among them where no graph is drawn.
    var grid: [Stat] {
        let extremes = hasGraph ? [] : [highest, lowest]
        return ([loss] + extremes + [overallSpeed, movingSpeed, maxSpeed]).compactMap(\.self)
    }

    /// How the line was made, for the rows that close *About*.
    var about: [Stat] { [trackPoints, inferredPath].compactMap(\.self) }

    /// The day and the hours the hike ran between, or `nil` for a line with no
    /// clock.
    ///
    /// One formatter for both ends, so a hike past midnight names both days,
    /// and the locale decides the order and the dash. A line with one moment
    /// says the day and that moment.
    var walkedText: String? {
        guard let walked else { return nil }
        guard walked.upperBound > walked.lowerBound else {
            return walked.lowerBound.formatted(date: .abbreviated, time: .shortened)
        }
        return (walked.lowerBound..<walked.upperBound).formatted(date: .abbreviated, time: .shortened)
    }

    /// The line under a hike's name: what kind of line it is, then
    /// ``walkedText``, or the hike's day for a line with no clock. The kind
    /// leads because the hike's row does not say it.
    ///
    /// - Parameter figures: `nil` until the line has been read.
    static func subtitle(_ figures: Self?, onDay day: Date) -> String {
        let when = figures?.walkedText ?? day.formatted(date: .abbreviated, time: .omitted)
        return [figures?.shape?.displayName, when].compactMap(\.self).joined(separator: " · ")
    }
}
