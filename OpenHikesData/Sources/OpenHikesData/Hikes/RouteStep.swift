//
//  RouteStep.swift
//  OpenHikesData
//
//  What *Edit Route* does to a line beyond cutting its ends and answering for
//  its sections.
//
//  The hike's line is derived: the saved line under its answers
//  (``RouteAssembly``), each step here in turn, then the two cuts. A step works
//  in metres along the line every step before it left, so their order is part
//  of them, and one is undone by leaving out the last.
//
//  - A stretch drawn where nobody recorded the hiker is
//    ``RouteProvenance/inferred``, with no time but the last fix's if drawn
//    over that. A line turned round or begun elsewhere loses its clock.
//  - A pause at the edge of a stretch belongs to the line on that side of it.
//    Drawn into the stretch, the ride it stands for would be walked ground. A
//    stretch that reaches an end of the line is a cut, and takes the pause.
//  - The clock a step leaves: a stretch drawn elsewhere took as long as it did,
//    pauses included, and one taken out loses its time. ``RouteSteps/Applied``
//    carries the time through a step that clears the clock, and the line it was
//    read off.
//  - A step that changes nothing: one that does not fit the line, or that would
//    grow it past ``RouteSteps/maximumPoints(from:)``, leaves it as it was.
//

import Algorithms
import CoreLocation
import Foundation

/// Ground a step draws that the line did not have. The only points a step
/// carries, in a field of the hike's record, so they are kept small and few
/// (``RouteSteps/maximumPathCoordinates``).
nonisolated public struct RoutePath: Codable, Equatable, Sendable {
    /// Latitude then longitude, to about a decimetre.
    public var flat: [Double]

    public static let straight = Self(flat: [])

    public init(flat: [Double]) {
        self.flat = flat
    }

    public init(_ coordinates: [CLLocationCoordinate2D]) {
        flat = coordinates.flatMap { [Self.rounded($0.latitude), Self.rounded($0.longitude)] }
    }

    private static let precision = 1_000_000.0
    private static let pair = 2

    private static func rounded(_ degrees: Double) -> Double {
        (degrees * precision).rounded() / precision
    }

    public var count: Int { flat.count / Self.pair }

    /// Inferred, with no height and no time.
    public var points: [RouteCoordinate] {
        (0..<count).map { index in
            RouteCoordinate(
                latitude: flat[index * Self.pair],
                longitude: flat[index * Self.pair + 1],
                provenance: .inferred
            )
        }
    }
}

/// One change to a line.
nonisolated public enum RouteStep: Codable, Equatable, Sendable {
    /// The path from the line's end back to its start.
    case closeLoop(RoutePath)
    /// The line, and then the same way back.
    case outAndBack
    /// Taken out, as a pause is: no distance and no trail.
    case pause(ClosedRange<Double>)
    case replace(ClosedRange<Double>, with: RoutePath)
    case reverse
    /// A loop begun at this distance along it.
    case startAt(Double)
    /// The cuts that stood when the next step was made, and the pauses on the
    /// line's own ends they took off.
    case trim(ClosedRange<Double>, endPauses: RouteTrim.EndPauses)

    public var pathCoordinateCount: Int {
        switch self {
        case let .closeLoop(path), let .replace(_, path): path.count
        case .outAndBack, .pause, .reverse, .startAt, .trim: 0
        }
    }

    /// Whether the line keeps its times, so that the recorded time can be read
    /// off what the step leaves.
    var keepsClock: Bool {
        switch self {
        case .reverse, .startAt: false
        case .closeLoop, .outAndBack, .pause, .replace, .trim: true
        }
    }

    /// Whether the time of the ground it takes off the line is not the walk's.
    var takesTimeOff: Bool {
        switch self {
        case .pause, .trim: true
        case .closeLoop, .outAndBack, .replace, .reverse, .startAt: false
        }
    }
}

nonisolated public enum RouteSteps {
    /// For all the steps of one hike. A point is about twenty bytes, in a
    /// record whose fields must stay under a megabyte together.
    public static let maximumPathCoordinates = 6000

    public struct Applied: Equatable, Sendable {
        public let route: [RouteCoordinate]
        /// Whether the line no longer starts where and when the one it was
        /// made from did.
        public let movesStart: Bool
        /// The same of its end.
        public let movesEnd: Bool
        /// By ``RouteTrim/recordedSeconds(of:)``, carried through the steps
        /// that take the line's clock.
        public let recordedSeconds: TimeInterval
        /// `false` for a last step that did not fit, which is not one to make.
        public let lastStepChangedLine: Bool
        /// The line before the first step that took its clock, with the fixes
        /// of a stretch redrawn since moved off the old ground. Empty while
        /// every step kept the clock.
        public let clockedRoute: [RouteCoordinate]
        public let cutTimes: CutTimes
    }

    /// When the walk begins and ends by its cuts, each `nil` while none has
    /// moved it. Followed cut by cut and not read off the line that is left: a
    /// step made after a cut can take the line's clock.
    public struct CutTimes: Equatable, Sendable {
        public private(set) var start: Date?
        public private(set) var end: Date?

        /// Takes in a cut that left `after` of `before`. One that leaves no
        /// times, or takes only ground with none, moves neither.
        public mutating func cut(_ before: [RouteCoordinate], to after: [RouteCoordinate]) {
            if let time = Self.first(in: after), time != Self.first(in: before) { start = time }
            if let time = Self.first(in: after.reversed()), time != Self.first(in: before.reversed()) { end = time }
        }

        private static func first(in line: some Sequence<RouteCoordinate>) -> Date? {
            line.first { $0.timestamp != nil }?.timestamp
        }
    }

    public static func pathCoordinateCount(of steps: [RouteStep]) -> Int {
        steps.reduce(0) { $0 + $1.pathCoordinateCount }
    }

    /// Doubled back once, and every path the steps may carry. Without a limit,
    /// a line doubled back, cut and doubled back again doubles with every
    /// pair.
    public static func maximumPoints(from count: Int) -> Int {
        count * 2 + maximumPathCoordinates
    }

    public static func applying(_ steps: [RouteStep], to line: [RouteCoordinate]) -> Applied {
        var route = line
        var movesStart = false
        var movesEnd = false
        var clock = RouteTrim.recordedSeconds(of: line)
        var recorded = clock
        var lastStepChangedLine = false
        var clockedRoute: [RouteCoordinate] = []
        var cutTimes = CutTimes()
        let limit = maximumPoints(from: line.count)
        for step in steps {
            let before = route
            let after = applying(step, to: before)
            lastStepChangedLine = after != before && after.count <= limit
            guard lastStepChangedLine else { continue }
            route = after
            let recordedNow = RouteTrim.recordedSeconds(of: after)
            if step.keepsClock { recorded += recordedNow - clock }
            if !step.keepsClock, clockedRoute.isEmpty { clockedRoute = before }
            if case .replace = step, !clockedRoute.isEmpty {
                clockedRoute = redrawn(walked(clockedRoute, stillOn: before), onto: after)
            }
            clock = recordedNow
            switch step {
            case .closeLoop, .outAndBack:
                movesEnd = true
            case .reverse, .startAt:
                movesStart = true
                movesEnd = true
            case .pause, .replace, .trim:
                if step.takesTimeOff { cutTimes.cut(before, to: after) }
                // Only the fix counts: a stretch redrawn up to the last point
                // leaves the walk ending where it did.
                if !isSameFix(route.first, before.first) { movesStart = true }
                if !isSameFix(route.last, before.last) { movesEnd = true }
            }
        }
        return Applied(
            route: route,
            movesStart: movesStart,
            movesEnd: movesEnd,
            recordedSeconds: recorded,
            lastStepChangedLine: lastStepChangedLine,
            clockedRoute: clockedRoute,
            cutTimes: cutTimes
        )
    }

    /// The points of `clocked`, an ``Applied/clockedRoute``, that `kept` still
    /// goes through, so that a drive cut off a line turned round is not left
    /// in Health's workout. Matched by place, because the step that cleared
    /// the clock took the times.
    public static func walked(_ clocked: [RouteCoordinate], stillOn kept: [RouteCoordinate]) -> [RouteCoordinate] {
        let places = Set(kept.map(Place.init))
        return clocked.filter { places.contains(Place($0)) }
    }

    /// `clocked` with each fix a redraw took off `line` put on the last one
    /// before it that `line` still goes through, or the first of those. So
    /// ``walked(_:stillOn:)`` keeps its time and its pause, where it drops a
    /// fix that was cut.
    private static func redrawn(_ clocked: [RouteCoordinate], onto line: [RouteCoordinate]) -> [RouteCoordinate] {
        let places = Set(line.map(Place.init))
        guard var spot = clocked.first(where: { places.contains(Place($0)) }) ?? line.first else { return clocked }
        return clocked.map { point in
            if places.contains(Place(point)) { spot = point }
            var moved = point
            moved.latitude = spot.latitude
            moved.longitude = spot.longitude
            moved.elevation = spot.elevation
            return moved
        }
    }

    private struct Place: Hashable {
        let latitude: Double
        let longitude: Double

        init(_ point: RouteCoordinate) {
            latitude = point.latitude
            longitude = point.longitude
        }
    }

    /// Where and when.
    private static func isSameFix(_ one: RouteCoordinate?, _ other: RouteCoordinate?) -> Bool {
        one?.latitude == other?.latitude && one?.longitude == other?.longitude && one?.timestamp == other?.timestamp
    }

    /// `line` with one step applied, or as it was where the step does not fit:
    /// a step kept with a hike must never lose the hike its line.
    public static func applying(_ step: RouteStep, to line: [RouteCoordinate]) -> [RouteCoordinate] {
        guard line.count > 1 else { return line }
        let result: [RouteCoordinate]
        switch step {
        case let .closeLoop(path): result = closed(line, along: path)
        case .outAndBack: result = endsMeet(line) ? line : line + returning(line).dropFirst()
        case let .pause(range): result = paused(line, across: range)
        case let .replace(range, path): result = replaced(line, across: range, with: path)
        case .reverse: result = withoutTimes(turned(line))
        case let .startAt(meters): result = rotated(line, to: meters)
        case let .trim(range, endPauses):
            result = RouteTrim.trimmed(line, keeping: range, takingOff: endPauses)
        }
        return result.count > 1 && result.lengthMeters > 0 ? result : line
    }

    // MARK: A stretch

    private struct Sides {
        /// The line's first point alone where the stretch reaches the start.
        var head: [RouteCoordinate]
        /// The line's last point alone where the stretch reaches the end.
        var tail: [RouteCoordinate]
    }

    private static func sides(of line: [RouteCoordinate], around range: ClosedRange<Double>) -> Sides? {
        let distances = RouteTrim.distances(along: line)
        guard let total = distances.last, let first = line.first, let last = line.last else { return nil }
        let lower = max(range.lowerBound, 0)
        let upper = min(range.upperBound, total)
        guard upper > lower else { return nil }
        var head = lower > 0 ? RouteTrim.trimmed(line, distances: distances, keeping: 0...lower) : [first]
        var tail = upper < total ? RouteTrim.trimmed(line, distances: distances, keeping: upper...total) : [last]
        // Too near an end to leave two points: the stretch reaches it.
        if head.isEmpty { head = [first] }
        if tail.isEmpty { tail = [last] }
        guard let ends = head.last, let begins = tail.first else { return nil }
        // A pause at either edge stays on its side.
        var headEnd = index(of: ends, near: lower, in: line, distances: distances)
        if let end = headEnd {
            let paused = line[(end + 1)...].prefix(while: \.isPauseBoundary)
            head += paused
            headEnd = end + paused.count
        }
        var tailBegin = index(of: begins, near: upper, in: line, distances: distances)
        if let begin = tailBegin, line[begin].isPauseBoundary {
            var stopped = begin - 1
            while stopped > 0, line[stopped].isPauseBoundary { stopped -= 1 }
            // Taken from the line, because the cut marked the fix after the
            // pause as the start of a line, which it is not here.
            tail = Array(line[stopped...begin]) + tail.dropFirst()
            tailBegin = stopped
        }
        if let headEnd, let tailBegin, headEnd >= tailBegin { return nil }
        return Sides(head: head, tail: tail)
    }

    /// Where a cut's point stands in the line: `nil` for one the cut made
    /// between two.
    private static func index(
        of point: RouteCoordinate,
        near meters: Double,
        in line: [RouteCoordinate],
        distances: [Double]
    ) -> Int? {
        var index = distances.partitioningIndex { $0 >= meters - RouteTrim.snapMeters }
        while index < line.count, distances[index] <= meters + RouteTrim.snapMeters {
            if isSameFix(line[index], point) { return index }
            index += 1
        }
        return nil
    }

    private static func replaced(
        _ line: [RouteCoordinate],
        across range: ClosedRange<Double>,
        with path: RoutePath
    ) -> [RouteCoordinate] {
        guard var sides = sides(of: line, around: range) else { return line }
        // The guess ends on the point its last leg arrives at.
        sides.tail[0].provenance = .inferred
        sides.tail[0].boundary = nil
        var way = Array(between(path.points, after: sides.head.last, before: sides.tail.first))
        keepLastTime(of: line, across: range, on: &way, between: sides)
        let drawn = sides.head + way + sides.tail
        // The time the stretch stood paused, which its new ground has no pause
        // to leave out.
        let paused = RouteTrim.recordedSeconds(of: drawn) - RouteTrim.recordedSeconds(of: line)
        guard paused > 0, let stop = pause(lasting: paused, after: sides.head) else { return drawn }
        return sides.head + [stop] + way + sides.tail
    }

    /// Puts the walk's last time on `way` where the stretch is drawn over its
    /// last fix, or the minutes up to it would leave the walk with nothing cut.
    /// It stands as far along the new ground as the fix did along the old, so
    /// that the way home past it stays ground with no time.
    private static func keepLastTime(
        of line: [RouteCoordinate],
        across range: ClosedRange<Double>,
        on way: inout [RouteCoordinate],
        between sides: Sides
    ) {
        guard let end = sides.tail.first, sides.tail.allSatisfy({ $0.timestamp == nil }),
              let last = line.lastIndex(where: { $0.timestamp != nil }), let time = line[last].timestamp,
              let start = sides.head.last, let began = sides.head.last(where: { $0.timestamp != nil })?.timestamp,
              time > began
        else { return }
        let before = RouteTrim.distances(along: line)
        let lower = max(range.lowerBound, 0)
        let share = (before[last] - lower) / (min(range.upperBound, before[before.count - 1]) - lower)
        let stretch = [start] + way + [end]
        let distances = RouteTrim.distances(along: stretch)
        let target = distances[distances.count - 1] * min(max(share, 0), 1)
        let next = min(max(distances.partitioningIndex { $0 >= target }, 1), distances.count - 1)
        var fix = RouteTrim.point(at: target, between: next - 1, and: next, of: stretch, distances: distances)
        fix.timestamp = time
        way.insert(fix, at: next - 1)
    }

    /// A leg of no length on the spot where `head` ends, `seconds` after its
    /// last time. `nil` for a head with no time.
    private static func pause(lasting seconds: TimeInterval, after head: [RouteCoordinate]) -> RouteCoordinate? {
        guard let spot = head.last, let began = head.last(where: { $0.timestamp != nil })?.timestamp else {
            return nil
        }
        return RouteCoordinate(
            latitude: spot.latitude,
            longitude: spot.longitude,
            elevation: spot.elevation,
            timestamp: began.addingTimeInterval(seconds),
            boundary: .paused
        )
    }

    /// Whether `line` ends near enough to where it began to have come back
    /// (``RouteShape/closingToleranceMeters``).
    public static func endsMeet(_ line: [RouteCoordinate]) -> Bool {
        guard let first = line.first, let last = line.last else { return false }
        return endsMeet(first.clCoordinate, last.clCoordinate)
    }

    public static func endsMeet(_ start: CLLocationCoordinate2D, _ end: CLLocationCoordinate2D) -> Bool {
        RouteGeometry.distanceMeters(from: start, to: end) <= RouteShape.closingToleranceMeters
    }

    private static func paused(_ line: [RouteCoordinate], across range: ClosedRange<Double>) -> [RouteCoordinate] {
        // A stretch that reaches an end leaves nothing to pause between, so it
        // is a cut.
        let distances = RouteTrim.distances(along: line)
        guard let total = distances.last else { return line }
        // Asked of the points and not of the distance alone: where one stands
        // a hair from the end, a saved hike has its pause there.
        func leavesNothing(in kept: ClosedRange<Double>) -> Bool {
            RouteTrim.trimmed(line, distances: distances, keeping: kept).isEmpty
        }
        if range.lowerBound <= 0 || leavesNothing(in: 0...range.lowerBound) {
            return RouteTrim.trimmed(line, distances: distances, keeping: min(range.upperBound, total)...total)
        }
        if range.upperBound >= total || leavesNothing(in: range.upperBound...total) {
            return RouteTrim.trimmed(line, distances: distances, keeping: 0...range.lowerBound)
        }
        guard var sides = sides(of: line, around: range) else { return line }
        sides.tail[0].boundary = .paused
        sides.tail[0].provenance = nil
        return sides.head + sides.tail
    }

    /// A router's answer includes both ends, which the line already has.
    private static func between(
        _ points: [RouteCoordinate],
        after first: RouteCoordinate?,
        before last: RouteCoordinate?
    ) -> ArraySlice<RouteCoordinate> {
        var kept = points[...]
        if let first, let start = kept.first, isSameSpot(first, start) { kept = kept.dropFirst() }
        if let last, let end = kept.last, isSameSpot(last, end) { kept = kept.dropLast() }
        return kept
    }

    private static func isSameSpot(_ one: RouteCoordinate, _ other: RouteCoordinate) -> Bool {
        RouteGeometry.distanceMeters(from: one.clCoordinate, to: other.clCoordinate) <= RouteAssembly.joinMeters
    }

    // MARK: The whole line

    /// What a point says of the leg arriving at it goes to the leg's other
    /// end, which is where it arrives now.
    private static func turned(_ line: [RouteCoordinate]) -> [RouteCoordinate] {
        let last = line.count - 1
        return line.indices.map { index in
            var point = line[last - index]
            point.boundary = index == 0 ? nil : line[last - index + 1].boundary
            point.provenance = index == 0 ? nil : line[last - index + 1].provenance
            return point
        }
    }

    private static func withoutTimes(_ line: [RouteCoordinate]) -> [RouteCoordinate] {
        line.map { point in
            var plain = point
            plain.timestamp = nil
            return plain
        }
    }

    /// Inferred: nobody recorded it being walked.
    private static func returning(_ line: [RouteCoordinate]) -> [RouteCoordinate] {
        withoutTimes(turned(line)).enumerated().map { index, point in
            var back = point
            // A pause on the way out is one on the way back.
            if index > 0, !back.isPauseBoundary { back.provenance = .inferred }
            return back
        }
    }

    private static func closed(_ line: [RouteCoordinate], along path: RoutePath) -> [RouteCoordinate] {
        guard let first = line.first, let last = line.last, !isSameSpot(first, last) else { return line }
        var home = RouteCoordinate(latitude: first.latitude, longitude: first.longitude, elevation: first.elevation)
        home.provenance = .inferred
        // A path found while an end stood across a pause that a cut now takes
        // off is joined across that pause, or the ride would be walked ground.
        var way = path.points
        if let begins = way.first, isApart(begins, last) { arriveAcrossPause(at: &way[0]) }
        if let ends = way.last, isApart(ends, first) { arriveAcrossPause(at: &home) }
        return line + between(way, after: last, before: home) + [home]
    }

    /// How far from the line's end a path found from it may begin. The cut may
    /// take a point ``RouteTrim/snapMeters`` away, the router leaves out an
    /// end within 0.05 m of the trail, and ``RoutePath`` rounds by up to 0.08
    /// m. The rest is room: a small gap joined straight adds no ride, and a
    /// pause there would cut the walk in two.
    private static let pathEndToleranceMeters = 1.0

    /// Too far for the path to have been found from there.
    private static func isApart(_ one: RouteCoordinate, _ other: RouteCoordinate) -> Bool {
        RouteGeometry.distanceMeters(from: one.clCoordinate, to: other.clCoordinate) > pathEndToleranceMeters
    }

    private static func arriveAcrossPause(at point: inout RouteCoordinate) {
        point.boundary = .paused
        point.provenance = nil
    }

    private static func rotated(_ line: [RouteCoordinate], to meters: Double) -> [RouteCoordinate] {
        let distances = RouteTrim.distances(along: line)
        guard let total = distances.last, meters > 0, meters < total else { return line }
        let onward = RouteTrim.trimmed(line, distances: distances, keeping: meters...total)
        var round = RouteTrim.trimmed(line, distances: distances, keeping: 0...meters)
        guard let seam = onward.last, let begun = round.first else { return line }
        if isSameSpot(seam, begun) {
            round.removeFirst()
        } else {
            // Nobody recorded the gap between a loop's two ends, and it is now
            // in the middle of the line.
            round[0].provenance = .inferred
            round[0].boundary = nil
        }
        return withoutTimes(onward + round)
    }
}
