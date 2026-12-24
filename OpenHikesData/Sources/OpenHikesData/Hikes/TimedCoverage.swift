//
//  TimedCoverage.swift
//  OpenHikesData
//
//  How much of a line its clock covers, for every speed worked out from it.
//

import Foundation

/// The clock over a line, and the share of the line's length it covers.
///
/// A GPX can carry times on part of its track only, and a speed that divided
/// the whole length by that part would be a runner's: ten kilometres with a
/// clock on the last two. Cut by ``fraction``, the distance and the time
/// describe the same ground. ``HikeRouteStatistics`` keeps one of these for a
/// whole route and ``RouteSegments`` one for each segment, so the two read a
/// walk alike.
///
/// Metres between two stamped points count even where the points between them
/// carry no stamp, because the elapsed clock spans them either way: they are
/// pending until the next stamp claims them. Metres before the first stamp
/// are never pending, the leg arriving at it included, and those after the
/// last are never claimed.
nonisolated struct TimedCoverage: Sendable, Equatable {
    private(set) var firstTimestamp: Date?
    /// The stamp recorded last, which is not the latest where a clock steps back.
    private(set) var lastTimestamp: Date?
    /// The whole length, timed or not.
    private(set) var meters = 0.0
    private var timedMeters = 0.0
    private var pendingMeters = 0.0

    /// From the first stamp to the last, or `nil` unless the clock ran forward
    /// between them.
    var seconds: TimeInterval? {
        guard let firstTimestamp, let lastTimestamp, lastTimestamp > firstTimestamp else { return nil }
        return lastTimestamp.timeIntervalSince(firstTimestamp)
    }

    /// The share of the length between the first stamp and the last: 1 where
    /// both ends are stamped, and for a line with no length.
    var fraction: Double {
        guard meters > 0 else { return 1 }
        return min(timedMeters / meters, 1)
    }

    /// - Parameter legMeters: the length of the leg arriving at the point, and
    ///   0 for the line's first point, which arrives from nowhere.
    mutating func record(_ timestamp: Date?, legMeters: Double) {
        meters += legMeters
        if firstTimestamp != nil { pendingMeters += legMeters }
        guard let timestamp else { return }
        timedMeters += pendingMeters
        pendingMeters = 0
        firstTimestamp = firstTimestamp ?? timestamp
        lastTimestamp = timestamp
    }
}
