//
//  TrailStatsFigures.swift
//  OpenHikesShared
//
//  What the Trail Stats widget reads off the two payloads, beyond the chips the
//  Trail widget draws: the figures of its grid, when a walk arrives, and the
//  shape of the route's climb. The words are the widget target's, as the chips'
//  are (`TrailWidgetMetric.swift`).
//

import Foundation

public extension TrailWidgetMetric {
    /// What the line still climbs ahead of a walk. Absent with nothing left
    /// to climb, as a flat route's ascent is.
    static func ascentLeft(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters.isFinite, meters.rounded() > 0 else { return nil }
        return Self(kind: .ascentLeft, heightMeters: meters, locale: locale)
    }

    /// Absent for a route with no heights, and for one that never drops.
    static func descent(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters > 0 else { return nil }
        return Self(kind: .descent, heightMeters: meters, locale: locale)
    }

    /// Sea level is a real height, so this is absent only for a route with
    /// no heights.
    static func highPoint(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters.isFinite else { return nil }
        return Self(kind: .highPoint, heightMeters: meters, locale: locale)
    }

    /// The companion to ``highPoint(meters:locale:)``.
    static func lowPoint(meters: Double?, locale: Locale) -> Self? {
        guard let meters, meters.isFinite else { return nil }
        return Self(kind: .lowPoint, heightMeters: meters, locale: locale)
    }

    /// Absent in a walk's first minute, when "0 min" says only that it has
    /// just begun.
    static func elapsed(seconds: TimeInterval?) -> Self? {
        guard let seconds, seconds.isFinite, seconds >= TrailStatsFigures.shortestElapsedSeconds else { return nil }
        return Self(
            kind: .elapsed,
            value: WidgetFormat.elapsed(seconds: seconds),
            spokenValue: WidgetFormat.elapsed(seconds: seconds, width: .wide)
        )
    }
}

/// The numbers the figures below are held to.
enum TrailStatsFigures {
    /// How many figures the large size's grid has room for.
    static let gridLimit = 6
    /// The least time worth stating — see ``TrailWidgetMetric/elapsed(seconds:)``.
    static let shortestElapsedSeconds: TimeInterval = 60
}

public extension SharedTrailSnapshot {
    /// Whether somebody is on this trail: a position on it, or a walk along it.
    var isUnderWay: Bool { liveFix != nil || walk != nil }

    /// Whether there is anything to say of the way ahead of the hiker, by
    /// distance or by time. A walk off the trail, or one whose position is too
    /// old (``droppingOldPosition(at:)``), can have nothing.
    var knowsWayAhead: Bool { remainingDistanceMeters != nil || walk?.secondsLeft != nil }

    /// How much of the route the walk under way has covered, in metres, or
    /// `nil` with no walk.
    var coveredMeters: Double? {
        walk.map { $0.coveredFraction.clamped(to: 0...1) * totalDistanceMeters }
    }

    /// When the walk under way reaches the end it is going for, at its own pace:
    /// ``Walk/secondsLeft`` after this payload was written. `nil` with no walk, for
    /// one that is paused or finished, and for one with no estimate.
    ///
    /// A clock time holds between two writes, which a time left does not, and the
    /// widget is redrawn far less often than the walk moves.
    var arrival: Date? {
        guard let walk, walk.state == .active,
              let seconds = walk.secondsLeft, seconds.isFinite, seconds > 0 else { return nil }
        return updatedAt.addingTimeInterval(seconds)
    }

    /// The walk's time left, as a widget drawn at `now` may still state it.
    ///
    /// Nothing counts the estimate down, and a timeline can draw this payload hours
    /// after it was written. So it goes once its ``arrival`` has come. A paused
    /// walk has no arrival to pass, and keeps it.
    func secondsLeft(asOf now: Date) -> TimeInterval? {
        guard let seconds = walk?.secondsLeft else { return nil }
        if let arrival, arrival <= now { return nil }
        return seconds
    }

    /// The Trail Stats widget's grid, most useful first, leaving out what its
    /// heading says and any figure that is missing.
    ///
    /// Under way, it is the climb ahead, the height the hiker is at and the one
    /// they are going to, then what is behind them. The route's own climb and
    /// descent come last, and are drawn only where a figure before them is missing.
    /// With no way ahead to speak of it is the two heights the trail runs between,
    /// and what a walk has behind it.
    func statsGrid(locale: Locale = .current) -> [TrailWidgetMetric] {
        guard knowsWayAhead else {
            return TrailWidgetMetric.band(
                [
                    TrailWidgetMetric.highPoint(meters: elevationHighMeters, locale: locale),
                    TrailWidgetMetric.lowPoint(meters: elevationLowMeters, locale: locale),
                    TrailWidgetMetric.elapsed(seconds: walk?.activeSeconds),
                    TrailWidgetMetric.distance(meters: coveredMeters, locale: locale),
                ],
                limit: TrailStatsFigures.gridLimit
            )
        }
        return TrailWidgetMetric.band(
            [
                TrailWidgetMetric.ascentLeft(meters: walk?.ascentLeftMeters, locale: locale),
                TrailWidgetMetric.currentElevation(meters: liveFix?.elevationMeters, locale: locale),
                TrailWidgetMetric.highPoint(meters: elevationHighMeters, locale: locale),
                TrailWidgetMetric.elapsed(seconds: walk?.activeSeconds),
                TrailWidgetMetric.distance(meters: coveredMeters, locale: locale),
                TrailWidgetMetric.length(meters: totalDistanceMeters, locale: locale),
                TrailWidgetMetric.ascent(meters: elevationGainMeters, locale: locale),
                TrailWidgetMetric.descent(meters: elevationLossMeters, locale: locale),
            ],
            limit: TrailStatsFigures.gridLimit
        )
    }

    /// The shape of the route's climb, with the hiker on it while there is a
    /// live fix, or `nil` for a route with no heights.
    var statsProfile: TrailStatsProfile? {
        elevationProfileMeters.flatMap { heights in
            TrailStatsProfile(
                heights: heights,
                pauseIndices: elevationProfilePauseIndices ?? [],
                position: fractionComplete
            )
        }
    }
}

public extension SharedRecordingSnapshot {
    /// The Trail Stats widget's grid for a recording: everything it measures but
    /// its clock, which is the heading.
    func statsGrid(locale: Locale = .current) -> [TrailWidgetMetric] {
        TrailWidgetMetric.band(
            [
                TrailWidgetMetric.distance(meters: distanceMeters, locale: locale),
                TrailWidgetMetric.averageSpeed(metersPerSecond: averageSpeedMetersPerSecond, locale: locale),
                TrailWidgetMetric.ascent(meters: elevationGainMeters, locale: locale),
                TrailWidgetMetric.points(pointCount, locale: locale),
            ],
            limit: TrailStatsFigures.gridLimit
        )
    }
}

/// A route's heights, ready to draw: each one a level between the lowest and
/// the highest, at even steps along the route.
public struct TrailStatsProfile: Sendable, Equatable {
    /// The least relief the drawing is scaled to, or a route that rises and falls
    /// ten meters would fill the chart and read as a mountain.
    public static let minimumReliefMeters: Double = 100

    /// The heights, each `0` at the route's lowest point and `1` at
    /// ``minimumReliefMeters`` above it or at its highest, whichever is the
    /// further.
    public let levels: [Double]
    /// The walked pieces of the route, each a run of ``levels``, in order:
    /// one run for a route nothing breaks.
    ///
    /// A pause, a lift or the jump between two GPX segments is no climb
    /// (see ``SharedTrailSnapshot/elevationProfilePauseIndices``), so the
    /// line is drawn a piece at a time and nothing joins two of them.
    public let runs: [Range<Int>]
    /// Where the hiker is along the route, `0...1`, or `nil` with no fix.
    public let position: Double?

    /// `nil` for fewer than two heights, or for one that is not a number:
    /// there is no shape to draw.
    ///
    /// - Parameter pauseIndices: the heights a pause arrives at. One that
    ///   names no height, or the first, breaks nothing and is passed over.
    public init?(heights: [Double], pauseIndices: [Int] = [], position: Double? = nil) {
        guard heights.count > 1, heights.allSatisfy(\.isFinite),
              let low = heights.min(), let high = heights.max() else { return nil }
        let relief = max(high - low, Self.minimumReliefMeters)
        levels = heights.map { ($0 - low) / relief }
        var pieces: [Range<Int>] = []
        var start = 0
        for index in pauseIndices.sorted() where index > start && index < heights.count {
            pieces.append(start..<index)
            start = index
        }
        pieces.append(start..<heights.count)
        runs = pieces
        self.position = position.flatMap { $0.isFinite ? $0.clamped(to: 0...1) : nil }
    }

    /// The level `fraction` of the way along the route, read between the two
    /// heights either side of it: where the hiker's mark stands on the line.
    ///
    /// Between two pieces there is no line to stand on, so a place there
    /// takes the height of the nearer piece's end.
    public func level(at fraction: Double) -> Double {
        guard fraction.isFinite, let last = levels.indices.last else { return 0 }
        let place = fraction.clamped(to: 0...1) * Double(last)
        let lower = Int(place.rounded(.down))
        let upper = min(lower + 1, last)
        let share = place - Double(lower)
        if upper != lower, runs.contains(where: { $0.lowerBound == upper }) {
            return levels[share < Self.midway ? lower : upper]
        }
        return levels[lower] + (levels[upper] - levels[lower]) * share
    }

    /// The highest the line stands anywhere from one place along the route
    /// to another: at either of them, or at a height between the two. The
    /// line is straight from one height to the next, so nowhere else.
    public func highestLevel(over span: ClosedRange<Double>) -> Double {
        guard let last = levels.indices.last else { return 0 }
        let from = span.lowerBound.clamped(to: 0...1)
        let upTo = span.upperBound.clamped(to: 0...1)
        let first = Int((from * Double(last)).rounded(.up))
        let final = Int((upTo * Double(last)).rounded(.down))
        let between = first <= final ? levels[first...final].max() : nil
        return max(level(at: from), level(at: upTo), between ?? 0)
    }

    private static let midway = 0.5
}
