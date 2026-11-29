//
//  HikeDetailFigures.swift
//  OpenHikes
//
//  A hike's figures, each under its own name, so the hike's screen can put
//  every one where it belongs and no screen has to find a figure by the words
//  it is captioned with.
//
//  They were one list, which the screen cut in two: three in a strip and the
//  rest as rows under *Statistics*, six sections further down. Most of the
//  rest describe something drawn higher up. The highest and the lowest point
//  are the graph's, and are read on its readout (``ElevationChartReadout``).
//  The first and the last moment are when the hike was, which is the line
//  under its name (``walkedText``). What is left is a handful of figures
//  (``grid``), and two that say how the line was made (``about``).
//
//  A figure that moved beside what it describes must not be lost where that
//  is not drawn. A track with one height has no graph, so its height stays
//  among the statistics; a track with one moment has no hours to run
//  between, so the line under its name says the moment.
//
//  Every other screen that lists a line's figures still takes the list
//  (``all``), in the order it always had.
//

import Foundation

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
    /// with no clock. One moment, where the line has one clocked point, or
    /// the same moment on all of them.
    let walked: ClosedRange<Date>?
    /// Whether the hike's graph is drawn, which is where the highest and the
    /// lowest point are read — see ``ElevationChartView/draws(_:)``.
    let hasGraph: Bool

    /// Every figure, in the order a list reads them.
    var all: [Stat] {
        [
            distance, time, gain, loss, highest, lowest, overallSpeed, movingSpeed, maxSpeed,
            trackPoints, inferredPath, start, end,
        ].compactMap(\.self)
    }

    /// How big the hike is: the strip beside the graph.
    var headline: [Stat] { [distance, time, gain].compactMap(\.self) }

    /// The figures drawn nowhere else on the hike's screen, two to a row.
    ///
    /// The highest and the lowest point are among them where there is no
    /// graph to read them on: a track with a height on one point alone, whose
    /// one height is both, and was a row of the old list twice over.
    var grid: [Stat] {
        let extremes = hasGraph ? [] : [highest, lowest]
        return ([loss] + extremes + [overallSpeed, movingSpeed, maxSpeed]).compactMap(\.self)
    }

    /// How the line was made, for the rows that close *About*.
    var about: [Stat] { [trackPoints, inferredPath].compactMap(\.self) }

    /// When the hike was, as the line under its name: the day and the hours
    /// it ran between, or `nil` for a line with no clock, whose screen says
    /// the hike's day alone.
    ///
    /// One formatter for both ends, so a hike that ran past midnight names
    /// both days, and the locale decides the order and the dash. A line with
    /// one moment says the day and that moment: it was the *Start* and the
    /// *End* row alike, and a range from a moment to itself is not one.
    var walkedText: String? {
        guard let walked else { return nil }
        guard walked.upperBound > walked.lowerBound else {
            return walked.lowerBound.formatted(date: .abbreviated, time: .shortened)
        }
        return (walked.lowerBound..<walked.upperBound).formatted(date: .abbreviated, time: .shortened)
    }
}
