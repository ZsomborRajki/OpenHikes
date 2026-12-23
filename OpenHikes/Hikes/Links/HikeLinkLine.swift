//
//  HikeLinkLine.swift
//  OpenHikes
//
//  The `line` of a link's document: the points as an encoded polyline at six
//  decimals, and three streams beside them.
//
//  A reader refuses a stream one value short of the line, so the gaps a stored
//  line has are filled rather than left out:
//
//  - **Heights.** A point with none, or with one no place on Earth has, takes
//    its height from its neighbors, in proportion to the distance between them,
//    and the ends take the nearest there is.
//  - **Seconds.** The same for a point with no time, as a stretch drawn in
//    *Edit Route* has none. Then held from going backwards, which a reader
//    refuses too.
//  - **Breaks.** The points a pause ends at, where the reader starts a new
//    stretch.
//
//  A document over its budget sends fewer points:
//  ``HikeLinkLine/thinned(_:toAtMost:)`` says which.
//

import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct HikeLinkLine: Encodable, Equatable, Sendable {
    var points: String
    /// One height a point, in decimetres, or `nil` for a line with no heights.
    @WritesNull var elevations: String?
    /// One time a point, in whole seconds from the first, or `nil` for a trail.
    @WritesNull var seconds: String?
    /// The indexes of the points that start a stretch after a pause.
    var breaks: [Int]
    /// How many points ``points`` holds. Not written: the reader counts them.
    var pointCount: Int

    /// About ten centimetres on the ground.
    static let coordinateFactor = 1e6
    /// What the reader takes, in metres.
    static let heightRange = -1000.0...10_000.0

    init(route: [RouteCoordinate], kind: HikeLinkDocument.Kind) {
        let distances = Self.distances(along: route)
        points = HikeLinkPolyline.coordinates(route, factor: Self.coordinateFactor)
        let heights = Self.decimeters(of: route, along: distances)
        _elevations = WritesNull(wrappedValue: heights.isEmpty ? nil : HikeLinkPolyline.integers(heights))
        let clock = kind == .walk ? Self.seconds(of: route, along: distances) : []
        _seconds = WritesNull(wrappedValue: clock.isEmpty ? nil : HikeLinkPolyline.integers(clock))
        breaks = route.indices.dropFirst().filter { route[$0].isPauseBoundary }
        pointCount = route.count
    }

    private enum CodingKeys: String, CodingKey {
        case points = "points"
        case elevations = "elevations"
        case seconds = "seconds"
        case breaks = "breaks"
    }
}

nonisolated extension HikeLinkLine {
    /// `route` in at most `budget` points, and never fewer than two.
    ///
    /// The reader draws the line cut at its breaks, a piece of two points as a
    /// line and one of a single point as nothing. So every walked run and lone
    /// fix keeps its ``anchors(of:in:)``, and a stride spends the rest of the
    /// budget on the points between. A stride over the whole line would keep
    /// one point of a short run, or none, and a walk of short runs could arrive
    /// with no leg left.
    ///
    /// Where the anchors alone are over the budget, the pieces walked furthest
    /// keep theirs.
    static func thinned(_ route: [RouteCoordinate], toAtMost budget: Int) -> [RouteCoordinate] {
        let maxPoints = max(2, budget)
        guard route.count > maxPoints else { return route }
        let pieces = route.trailRuns.pieces
        let anchors = pieces.map { Self.anchors(of: $0, in: route) }
        let required = Set(anchors.joined())
        // Two points left for the stride at least: asked for fewer, it would
        // keep every point.
        let kept = required.count + 2 <= maxPoints
            ? decimatedIndices(count: route.count, maxPoints: maxPoints, keeping: required)
            : anchorsOfLongest(pieces, anchors: anchors, of: route, toAtMost: maxPoints)
        return points(of: route, at: kept)
    }

    /// The fewest points that keep every walked run.
    static func anchorCount(of route: [RouteCoordinate]) -> Int {
        route.trailRuns.pieces.reduce(0) { $0 + anchors(of: $1, in: route).count }
    }

    /// A run has turned back when its two ends are closer together than this
    /// share of the way from its start to its farthest point.
    static let turnBackFraction = 0.5

    /// The points that draw `piece` as what it is, in ascending order: its
    /// first and last, and, for a run that turned back, its turn. Drawn by its
    /// ends alone, a walk out to a viewpoint and back is a stub of a few
    /// metres, or nothing where the two are one spot as the document writes a
    /// point. A run that bends on its way somewhere is drawn by its ends.
    static func anchors(of piece: Range<Int>, in route: [RouteCoordinate]) -> [Int] {
        let first = piece.lowerBound, last = piece.upperBound - 1
        guard first < last else { return [first] }
        guard last > first + 1 else { return [first, last] }
        let spot = HikeLinkPolyline.position(of: route[first], factor: coordinateFactor)
        let start = route[first].clCoordinate
        var turn: Int?
        var reach = 0.0
        for index in (first + 1)..<last {
            let meters = RouteGeometry.distanceMeters(from: start, to: route[index].clCoordinate)
            if meters > reach, HikeLinkPolyline.position(of: route[index], factor: coordinateFactor) != spot {
                turn = index
                reach = meters
            }
        }
        guard let turn else { return [first, last] }
        let chord = RouteGeometry.distanceMeters(from: start, to: route[last].clCoordinate)
        let endsAsOne = HikeLinkPolyline.position(of: route[last], factor: coordinateFactor) == spot
        return endsAsOne || chord < reach * turnBackFraction ? [first, turn, last] : [first, last]
    }

    /// The anchors of the pieces walked furthest, equal lengths in route order.
    /// A piece is kept whole or left out, so one too big for what is left
    /// leaves it to the shorter ones after it. The line's two ends stay
    /// whatever goes, because the reader puts its start and finish there.
    private static func anchorsOfLongest(
        _ pieces: [Range<Int>],
        anchors: [[Int]],
        of route: [RouteCoordinate],
        toAtMost maxPoints: Int
    ) -> [Int] {
        let lengths = pieces.map { piece in
            let meters = zip(route[piece], route[piece].dropFirst()).reduce(0.0) { sum, leg in
                sum + leg.1.legMeters(from: leg.0)
            }
            // A non-finite length would make the order below inconsistent.
            return meters.isFinite ? meters : 0
        }
        let ranked = pieces.indices.sorted { lengths[$0] != lengths[$1] ? lengths[$0] > lengths[$1] : $0 < $1 }
        // Flags rather than a set, whose difference walks the whole set once a
        // piece: a line of forty thousand runs took seconds.
        var isKept = [Bool](repeating: false, count: route.count)
        isKept[0] = true
        isKept[route.count - 1] = true
        var keptCount = 2
        for piece in ranked {
            // A piece's anchors are distinct, so each one not yet kept adds
            // one.
            let added = anchors[piece].count { !isKept[$0] }
            guard keptCount + added <= maxPoints else { continue }
            for index in anchors[piece] { isKept[index] = true }
            keptCount += added
        }
        return isKept.indices.filter { isKept[$0] }
    }

    /// The points at `indices`, which ascend, each opening a new stretch where
    /// a pause lies between it and the one before: a piece left out never joins
    /// the two either side of it.
    private static func points(of route: [RouteCoordinate], at indices: [Int]) -> [RouteCoordinate] {
        var previous: Int?
        return indices.map { index in
            var point = route[index]
            if let previous, route[(previous + 1)...index].contains(where: \.isPauseBoundary) {
                point.boundary = .paused
            }
            previous = index
            return point
        }
    }

    /// None for a line without a height the reader would take.
    static func decimeters(of route: [RouteCoordinate], along distances: [Double]) -> [Int] {
        let heights = route.map { point in
            point.elevation.flatMap { heightRange.contains($0) ? $0 : nil }
        }
        return filled(heights, along: distances).map { Int(($0 * decimetersPerMeter).rounded()) }
    }

    private static let decimetersPerMeter = 10.0

    /// In whole seconds from the line's first time, or none for a line whose
    /// clock does not run forwards from its first time to its last.
    static func seconds(of route: [RouteCoordinate], along distances: [Double]) -> [Int] {
        guard let start = route.first(where: { $0.timestamp != nil })?.timestamp,
              let end = route.last(where: { $0.timestamp != nil })?.timestamp,
              end > start
        else { return [] }
        var previous = 0
        return filled(route.map { $0.timestamp?.timeIntervalSince(start) }, along: distances).map { offset in
            previous = max(previous, Int(offset.rounded()))
            return previous
        }
    }

    /// How far along `route` each point is, a pause adding nothing.
    static func distances(along route: [RouteCoordinate]) -> [Double] {
        var total = 0.0
        return route.indices.map { index in
            if index > 0 { total += route[index].legMeters(from: route[index - 1]) }
            return total
        }
    }

    /// `values` with each `nil` filled: between two values in proportion to
    /// `distances`, and at the ends with the nearest. None when there is no
    /// value to fill from.
    static func filled(_ values: [Double?], along distances: [Double]) -> [Double] {
        let known = values.indices.filter { values[$0] != nil }
        guard let first = known.first, let last = known.last else { return [] }
        var result = values.map { $0 ?? 0 }
        for index in 0..<first { result[index] = result[first] }
        for index in (last + 1)..<result.count { result[index] = result[last] }
        for (from, to) in zip(known, known.dropFirst()) where to > from + 1 {
            let span = distances[to] - distances[from]
            for index in (from + 1)..<to {
                let fraction = span > 0 ? (distances[index] - distances[from]) / span : 0
                result[index] = result[from] + (result[to] - result[from]) * fraction
            }
        }
        return result
    }
}

/// Google's encoded-polyline algorithm, as a link's document uses it: for the
/// coordinates at six decimals, and on its own for a stream of whole numbers.
/// ``CommunityRouteOutline`` writes it at five decimals.
nonisolated enum HikeLinkPolyline {
    static func coordinates(_ route: [RouteCoordinate], factor: Double) -> String {
        var text = ""
        text.unicodeScalars.reserveCapacity(route.count * 8)
        var previousLatitude = 0
        var previousLongitude = 0
        for point in route {
            let (latitude, longitude) = position(of: point, factor: factor)
            append(latitude - previousLatitude, to: &text)
            append(longitude - previousLongitude, to: &text)
            previousLatitude = latitude
            previousLongitude = longitude
        }
        return text
    }

    /// Two points at one position are one spot to the reader.
    static func position(of point: RouteCoordinate, factor: Double) -> (latitude: Int, longitude: Int) {
        (Int((point.latitude * factor).rounded()), Int((point.longitude * factor).rounded()))
    }

    static func integers(_ values: [Int]) -> String {
        var text = ""
        text.unicodeScalars.reserveCapacity(values.count * 2)
        var previous = 0
        for value in values {
            append(value - previous, to: &text)
            previous = value
        }
        return text
    }

    private static let offset = 63
    private static let continuation = 0x20
    private static let digitMask = 0x1f
    private static let digitBits = 5

    /// Every digit is printable ASCII by construction, so the scalar cannot
    /// fail.
    private static func append(_ difference: Int, to text: inout String) {
        var remaining = difference < 0 ? ~(difference << 1) : difference << 1
        while remaining >= continuation {
            text.unicodeScalars.append(UnicodeScalar(UInt8((continuation | (remaining & digitMask)) + offset)))
            remaining >>= digitBits
        }
        text.unicodeScalars.append(UnicodeScalar(UInt8(remaining + offset)))
    }
}
