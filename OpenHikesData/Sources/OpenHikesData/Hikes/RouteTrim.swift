//
//  RouteTrim.swift
//  OpenHikesData
//
//  A line with its ends cut off: what *Edit Route* keeps when the hiker drags
//  its start or its end inward. Every point between the cuts stays exactly as
//  it was saved.
//
//  Where a cut falls: in metres along the line, on the axis ``RouteProfile``
//  measures. Between two points it makes a point of its own, so a sparse line
//  is cut where the handle stands. Within ``snapMeters`` of a point it takes
//  that point, so a handle dragged back gives the line it was. Inside a stretch
//  with no times (``RouteStep``) its time is read off the stamped points either
//  side, by distance, or the walk would lose the whole crossing's time, or none
//  of it.
//
//  A pause at a cut: the two fixes either side of a pause stand at one
//  distance. A line cut there ends on the fix before it or begins on the fix
//  after it, never with the pause itself. A cut standing on the line's own end
//  is an end left alone, and keeps every point. Where a recording ends on a
//  pause with nothing walked past it, such as a drive home, only ``EndPauses``
//  can take that last fix off.
//

import Algorithms
import CoreLocation
import Foundation

nonisolated public enum RouteTrim {
    /// How near a cut may come to a point of the line and take it.
    public static let snapMeters = 0.5

    /// The ends of a line at which a cut standing on the end itself takes off
    /// the pause there: see *A pause at a cut* in the file header.
    ///
    /// Hikes keep the raw number on devices and in iCloud, so a bit never
    /// changes its meaning.
    public struct EndPauses: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// The line begins on the fix after the pause it opens with.
        public static let start = Self(rawValue: 1 << 0)
        /// The line ends on the fix before the pause it closes with.
        public static let end = Self(rawValue: 1 << 1)
    }

    /// How far along `route` each of its points stands, in metres, by the rule
    /// ``RouteProfile/distances`` follows: a leg a pause opened adds nothing.
    public static func distances(along route: [RouteCoordinate]) -> [Double] {
        var distances: [Double] = []
        distances.reserveCapacity(route.count)
        var cumulative = 0.0
        var previous: RouteCoordinate?
        for point in route {
            cumulative += previous.map(point.legMeters(from:)) ?? 0
            distances.append(cumulative)
            previous = point
        }
        return distances
    }

    /// The part of `route` between two distances along it: see the file
    /// header.
    ///
    /// - Parameter distances: ``distances(along:)`` of the same route.
    /// - Parameter pauses: the ends where a cut standing on the end takes off
    ///   the pause there.
    /// - Returns: the kept line, or nothing when the two cuts leave fewer than
    ///   two points, or no length.
    public static func trimmed(
        _ route: [RouteCoordinate],
        distances: [Double],
        keeping range: ClosedRange<Double>,
        takingOff pauses: EndPauses = []
    ) -> [RouteCoordinate] {
        guard route.count > 1, distances.count == route.count, let total = distances.last else { return [] }
        let start = min(max(range.lowerBound, 0), total)
        let end = min(max(range.upperBound, 0), total)
        guard end > start else { return [] }

        let head = startCut(of: route, distances: distances, at: start, isCut: start > 0 || pauses.contains(.start))
        let tail = endCut(of: route, distances: distances, at: end, isCut: end < total || pauses.contains(.end))
        var kept: [RouteCoordinate] = []
        if let made = head.made { kept.append(made) }
        if head.firstWhole <= tail.lastWhole {
            kept.append(contentsOf: route[head.firstWhole...tail.lastWhole])
        }
        if let made = tail.made { kept.append(made) }
        guard kept.count > 1 else { return [] }
        // A cut that takes a point with no time is timed as one that makes a
        // point there, or the walk's clock, its recorded time and its workout
        // all lose the crossing.
        if head.made == nil, kept[0].timestamp == nil {
            let index = head.firstWhole
            kept[0].timestamp = time(at: distances[index], between: index, and: index, of: route, distances: distances)
        }
        if tail.made == nil, kept[kept.count - 1].timestamp == nil {
            let index = tail.lastWhole
            kept[kept.count - 1].timestamp = time(
                at: distances[index], between: index, and: index, of: route, distances: distances
            )
        }
        // A boundary and a provenance describe the leg leading to a point, and
        // nothing leads to a new first one. The line's own first point is left
        // as it was saved.
        if head.made != nil || head.firstWhole > 0 {
            kept[0].boundary = nil
            kept[0].provenance = nil
        }
        return kept
    }

    /// The same, measuring the line first.
    public static func trimmed(
        _ route: [RouteCoordinate],
        keeping range: ClosedRange<Double>,
        takingOff pauses: EndPauses = []
    ) -> [RouteCoordinate] {
        trimmed(route, distances: distances(along: route), keeping: range, takingOff: pauses)
    }

    /// How long `route` was being recorded: the gaps between its stamped
    /// points, less every gap a pause opened. See
    /// `PreparedRecording.recordedSeconds` for why it is the points and not
    /// the clock.
    ///
    /// Points with no time between two that have one (``RouteStep``) are
    /// inside the gap: the hiker was walking across them.
    public static func recordedSeconds(of route: [RouteCoordinate]) -> TimeInterval {
        var total = 0.0
        var began: Date?
        var isPaused = false
        for point in route {
            if point.isPauseBoundary { isPaused = true }
            guard let arrived = point.timestamp else { continue }
            if let began, !isPaused, arrived > began { total += arrived.timeIntervalSince(began) }
            began = arrived
            isPaused = false
        }
        return total
    }

    // MARK: The two cuts

    private struct StartCut {
        /// The point the cut made, when it fell between two.
        var made: RouteCoordinate?
        var firstWhole: Int
    }

    private struct EndCut {
        var lastWhole: Int
        var made: RouteCoordinate?
    }

    /// Where the kept line begins. `start` is short of the line's end, so a
    /// point stands past it.
    ///
    /// - Parameter isCut: `false` for an end left alone, which keeps every
    ///   point it had.
    private static func startCut(
        of route: [RouteCoordinate],
        distances: [Double],
        at start: Double,
        isCut: Bool
    ) -> StartCut {
        guard isCut else { return StartCut(firstWhole: 0) }
        // The first point past the cut. Every point at the cut's own distance
        // is before it, so across a pause the one taken is the fix after it.
        let upper = min(distances.partitioningIndex { $0 > start }, route.count - 1)
        let lower = max(upper - 1, 0)
        if start - distances[lower] <= snapMeters { return StartCut(firstWhole: lower) }
        if distances[upper] - start <= snapMeters { return StartCut(firstWhole: upper) }
        return StartCut(
            made: point(at: start, between: lower, and: upper, of: route, distances: distances),
            firstWhole: upper
        )
    }

    /// Where the kept line ends. `end` is past the line's start, so a point
    /// stands before it.
    private static func endCut(
        of route: [RouteCoordinate],
        distances: [Double],
        at end: Double,
        isCut: Bool
    ) -> EndCut {
        guard isCut else { return EndCut(lastWhole: route.count - 1) }
        // The first point at or past the cut. Of the points at the cut's own
        // distance it is the first, so across a pause the one taken is the
        // fix before it.
        let upper = min(distances.partitioningIndex { $0 >= end }, route.count - 1)
        let lower = max(upper - 1, 0)
        if distances[upper] - end <= snapMeters { return EndCut(lastWhole: upper) }
        if end - distances[lower] <= snapMeters { return EndCut(lastWhole: lower) }
        return EndCut(
            lastWhole: lower,
            made: point(at: end, between: lower, and: upper, of: route, distances: distances)
        )
    }

    /// The spot `target` metres along the line, on the leg between two of its
    /// points. What the leg was comes off the point it arrives at, which is
    /// the end that says so (see ``RouteProvenance``).
    private static func point(
        at target: Double,
        between lower: Int,
        and upper: Int,
        of route: [RouteCoordinate],
        distances: [Double]
    ) -> RouteCoordinate {
        let from = route[lower]
        let to = route[upper]
        let length = distances[upper] - distances[lower]
        let fraction = length > 0 ? (target - distances[lower]) / length : 0
        let coordinate = RouteGeometry.interpolate(from: from.clCoordinate, to: to.clCoordinate, fraction: fraction)
        var elevation: Double?
        if let low = from.elevation, let high = to.elevation, low.isFinite, high.isFinite {
            elevation = low + (high - low) * fraction
        }
        let timestamp = time(at: target, between: lower, and: upper, of: route, distances: distances)
        return RouteCoordinate(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            elevation: elevation,
            timestamp: timestamp,
            motion: to.motion,
            provenance: to.provenance
        )
    }

    /// The clock `target` metres along the line, on the leg between `lower`
    /// and `upper`, read off the nearest stamped points either side by
    /// distance. `nil` where either side has none, or a pause stands between
    /// them, whose length says nothing of where the hiker was when.
    public static func time(
        at target: Double,
        between lower: Int,
        and upper: Int,
        of route: [RouteCoordinate],
        distances: [Double]
    ) -> Date? {
        guard let before = route[...lower].lastIndex(where: { $0.timestamp != nil }),
              let after = route[upper...].firstIndex(where: { $0.timestamp != nil }),
              let began = route[before].timestamp, let arrived = route[after].timestamp
        else { return nil }
        // A point asked for itself, with a time of its own.
        guard after > before else { return began }
        guard !route[(before + 1)...after].contains(where: \.isPauseBoundary) else { return nil }
        let span = distances[after] - distances[before]
        let fraction = span > 0 ? (target - distances[before]) / span : 0
        return began.addingTimeInterval(arrived.timeIntervalSince(began) * fraction)
    }
}
