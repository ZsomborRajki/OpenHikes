//
//  RouteClockedLine.swift
//  OpenHikesData
//
//  The line a workout is written from, where a step took the line's clock: the
//  line before that step, which every later step is made on as well. A cut
//  takes its fixes off, and a stretch drawn elsewhere takes them along.
//

import Foundation

nonisolated public struct RouteClockedLine: Equatable, Sendable {
    /// The line before the first step that took its clock.
    private let clocked: [RouteCoordinate]
    /// The edited line, where a point's time is its index in `clocked`. So it
    /// can be turned round, and ``RouteTrim`` gives a point it makes between
    /// two its share of the way from one to the other.
    private var marked: [RouteCoordinate]

    /// Added to the indices past a loop's old seam. Far more than any line has
    /// points, so that a point made between the walk's end and its start is
    /// given an index that is not in the walk.
    private static let round = 0x1p30
    private static let fractionsOfALeg = 0x1p16

    init(_ clocked: [RouteCoordinate]) {
        self.clocked = clocked
        marked = clocked.enumerated().map { index, point in
            var point = point
            point.timestamp = Date(timeIntervalSinceReferenceDate: Double(index))
            return point
        }
    }

    mutating func make(_ step: RouteStep) {
        marked = switch step {
        case .reverse: RouteSteps.turned(marked)
        case let .startAt(meters):
            RouteSteps.halves(of: marked, at: meters).map { halves in
                Self.placed(halves.onward) + Self.placed(halves.round, on: Self.round)
            } ?? marked
        case let .replace(range, path): Self.redrawn(marked, across: range, along: path)
        case .closeLoop, .outAndBack, .pause, .trim: RouteSteps.applying(step, to: marked)
        }
    }

    /// Rounded, so that adding `round` loses nothing: the point a loop is begun
    /// at is in both halves, and has to have one index.
    private static func placed(_ line: [RouteCoordinate], on forward: Double = 0) -> [RouteCoordinate] {
        line.map { point in
            var point = point
            point.timestamp = point.timestamp.map { mark in
                let index = (mark.timeIntervalSinceReferenceDate * fractionsOfALeg).rounded() / fractionsOfALeg
                return Date(timeIntervalSinceReferenceDate: index + forward)
            }
            return point
        }
    }

    /// As ``RouteSteps`` draws it, with each point the stretch had as far along
    /// the new ground as it was along the old.
    private static func redrawn(
        _ line: [RouteCoordinate],
        across range: ClosedRange<Double>,
        along path: RoutePath
    ) -> [RouteCoordinate] {
        guard var sides = RouteSteps.sides(of: line, around: range), let begins = sides.head.last else { return line }
        sides.tail[0].provenance = .inferred
        sides.tail[0].boundary = nil
        let ends = sides.tail[0]
        let stretch = [begins] + RouteSteps.between(path.points, after: begins, before: ends) + [ends]
        let drawn = RouteTrim.distances(along: stretch)
        let distances = RouteTrim.distances(along: line)
        let lower = max(range.lowerBound, 0)
        let length = min(range.upperBound, distances[distances.count - 1]) - lower
        let standing = Set((sides.head + sides.tail).compactMap(\.timestamp))
        var way: [RouteCoordinate] = []
        var next = 1
        for (point, meters) in zip(line, distances) {
            guard let mark = point.timestamp, !standing.contains(mark) else { continue }
            let target = drawn[drawn.count - 1] * min(max((meters - lower) / length, 0), 1)
            while next < stretch.count - 1, drawn[next] <= target {
                way.append(stretch[next])
                next += 1
            }
            var moved = RouteTrim.point(at: target, between: next - 1, and: next, of: stretch, distances: drawn)
            moved.timestamp = mark
            way.append(moved)
        }
        return sides.head + way + stretch[next..<(stretch.count - 1)] + sides.tail
    }

    /// The walk in the order it was walked, cut as `cut` cuts the edited line.
    /// What a cut took from between two points is a pause.
    public func workoutRoute(cutBy cut: RouteStep? = nil) -> [RouteCoordinate] {
        var line = self
        if let cut { line.make(cut) }
        var places: [Double: RouteCoordinate] = [:]
        var joined: Set<ClosedRange<Double>> = []
        var previous: Double?
        for point in line.marked {
            if point.isPauseBoundary { previous = nil }
            let mark = point.timestamp?.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.round)
            guard let mark, mark <= Double(clocked.count - 1) else { continue }
            if let previous { joined.insert(min(previous, mark)...max(previous, mark)) }
            places[mark] = point
            previous = mark
        }
        let distances = RouteTrim.distances(along: clocked)
        let marks = places.keys.sorted()
        return marks.indices.map { index in
            let mark = marks[index]
            let follows = index > 0 && joined.contains(marks[index - 1]...mark)
            let isFollowed = index + 1 < marks.count && joined.contains(mark...marks[index + 1])
            // As ``RouteTrim`` times a cut that takes a point with no time.
            let isCut = !follows || !isFollowed
            var point = point(at: mark, standingOn: places[mark], timed: isCut, distances: distances)
            if index > 0, !follows { point.boundary = .paused }
            return point
        }
    }

    /// - Parameter timed: whether a point with no time is given one.
    private func point(
        at mark: Double,
        standingOn place: RouteCoordinate?,
        timed: Bool,
        distances: [Double]
    ) -> RouteCoordinate {
        let lower = Int(mark.rounded(.down))
        let upper = Int(mark.rounded(.up))
        var point = clocked[upper]
        if let place, place.latitude != point.latitude || place.longitude != point.longitude {
            point.latitude = place.latitude
            point.longitude = place.longitude
            point.elevation = place.elevation
            if place.isInferred { point.provenance = .inferred }
        }
        // No pause opened the leg a point was made on.
        if lower < upper { point.boundary = nil }
        if lower < upper || (timed && point.timestamp == nil) {
            let meters = distances[lower] + (distances[upper] - distances[lower]) * (mark - Double(lower))
            point.timestamp = RouteTrim.time(
                at: meters, between: lower, and: upper, of: clocked, distances: distances
            )
        }
        return point
    }
}
