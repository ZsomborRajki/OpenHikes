//
//  HikeLinkLine.swift
//  OpenHikes
//
//  The `line` of a link's document: the points as an encoded polyline at six
//  decimals, and three streams beside them, one value a point each.
//
//  A reader refuses a stream that is short of the line by one value, so the
//  gaps a stored line has are filled here rather than left out:
//
//  - **Heights.** A point with none, or with one no place on Earth has, takes
//    the height its neighbours give it, in proportion to the distance between
//    them, and the ends take the nearest height there is. No height anywhere
//    is `null`.
//  - **Seconds.** The same, for a point with no time: a stretch *Edit Route*
//    drew where nobody recorded the hiker carries none (``RouteProvenance``).
//    Then held from going backwards, which a reader also refuses, so a fix
//    whose clock stepped back reads as the one before it. A trail has none.
//  - **Breaks.** The points a pause ends at (``RouteBoundary``), which is
//    where the reader starts a new stretch, as the GPX export starts a new
//    `<trkseg>`.
//
//  ## Thinned to fit, never across a pause
//
//  A document over its budget sends fewer points (``thinned(_:toAtMost:)``),
//  and the reader draws what is left as the line cut at its breaks: a piece
//  of two points or more as a line, one of a single point as nothing. So the
//  line is thinned by its pieces (``TrailRuns/pieces``), the walked runs and
//  the lone fixes between two pauses. Every piece keeps its anchors: its
//  first and last point, which keeps a point either side of every break and
//  every run a line, and, for a run that ends where it began as the document
//  writes a point, its point farthest from there, without which the reader
//  would draw it from a spot to itself, as nothing (``anchors(of:in:)``). The
//  stride (`decimatedIndices(count:maxPoints:keeping:)`, the widget's and the
//  watch's) spends the rest of the budget on the points between. A stride
//  over the whole line kept one point of a run shorter than the stride, or
//  none, and carried its pause onto the next point kept: a walk of short
//  runs could reach the reader with no walked leg left (#1989).
//
//  Where the anchors of every piece come to more than the budget, whole
//  pieces give way by how far was walked along each, the least first and
//  equal lengths in route order: a lone fix, which draws nothing, before any
//  run that covers ground. A run kept is drawn straight between its two
//  ends, or out to its farthest point and back where it ends where it began,
//  which is the one run that costs three points. A piece that gave way is
//  left out, and the pause before it opens the next point kept, so no two
//  runs are ever joined across the stretch between them. The line's first
//  and last points stay whatever gives way, because the reader puts its
//  start and finish there.
//

import Foundation
import OpenHikesData
import OpenHikesShared

/// The line a link's document draws.
nonisolated struct HikeLinkLine: Encodable, Equatable, Sendable {
    /// The coordinates, by the encoded-polyline algorithm at six decimals.
    var points: String
    /// One height a point, in decimetres, as an integer stream, or `nil` for
    /// a line with no heights at all.
    var elevations: String?
    /// One time a point, in whole seconds from the first, as an integer
    /// stream, or `nil` for a trail.
    var seconds: String?
    /// The indexes of the points that start a stretch after a pause.
    var breaks: [Int]
    /// How many points ``points`` holds. Not written: the reader counts them.
    var pointCount: Int

    /// Six decimals of a degree: about ten centimetres on the ground.
    static let coordinateFactor = 1e6
    /// The lowest and highest heights the reader takes, in metres.
    static let heightRange = -1000.0...10_000.0

    init(route: [RouteCoordinate], kind: HikeLinkDocument.Kind) {
        let distances = Self.distances(along: route)
        points = HikeLinkPolyline.coordinates(route, factor: Self.coordinateFactor)
        let heights = Self.decimeters(of: route, along: distances)
        elevations = heights.isEmpty ? nil : HikeLinkPolyline.integers(heights)
        let clock = kind == .walk ? Self.seconds(of: route, along: distances) : []
        seconds = clock.isEmpty ? nil : HikeLinkPolyline.integers(clock)
        breaks = route.indices.dropFirst().filter { route[$0].isPauseBoundary }
        pointCount = route.count
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(points, forKey: .points)
        try container.encode(elevations, forKey: .elevations)
        try container.encode(seconds, forKey: .seconds)
        try container.encode(breaks, forKey: .breaks)
    }

    private enum CodingKeys: String, CodingKey {
        case points = "points"
        case elevations = "elevations"
        case seconds = "seconds"
        case breaks = "breaks"
    }
}

nonisolated extension HikeLinkLine {
    /// `route` in at most `budget` points, and never fewer than two: the
    /// anchors of every piece and the stride between them, or, where those
    /// anchors are more than `budget`, the anchors of the longest pieces that
    /// fit. See this file's header.
    static func thinned(_ route: [RouteCoordinate], toAtMost budget: Int) -> [RouteCoordinate] {
        let maxPoints = max(2, budget)
        guard route.count > maxPoints else { return route }
        let pieces = route.trailRuns.pieces
        let anchors = pieces.map { Self.anchors(of: $0, in: route) }
        let required = Set(anchors.joined())
        // Two points left for the stride at least, which then keeps exactly
        // `maxPoints`: asked for fewer, it would keep every point.
        let kept = required.count + 2 <= maxPoints
            ? decimatedIndices(count: route.count, maxPoints: maxPoints, keeping: required)
            : anchorsOfLongest(pieces, anchors: anchors, of: route, toAtMost: maxPoints)
        return points(of: route, at: kept)
    }

    /// The points that draw `piece` as what it is, in ascending order: its
    /// first and its last, and, where those two are one spot as the document
    /// writes a point, the piece's point farthest from there, the first of
    /// equals, unless every point is that spot. The reader draws a run kept
    /// by its ends as the straight line between them, so a run that ends
    /// where it began would be drawn from a spot to itself, which is nothing.
    private static func anchors(of piece: Range<Int>, in route: [RouteCoordinate]) -> [Int] {
        let first = piece.lowerBound, last = piece.upperBound - 1
        guard first < last else { return [first] }
        let spot = HikeLinkPolyline.position(of: route[first], factor: coordinateFactor)
        guard last > first + 1, HikeLinkPolyline.position(of: route[last], factor: coordinateFactor) == spot else {
            return [first, last]
        }
        let start = route[first].clCoordinate
        var turn: Int?
        var farthest = 0.0
        for index in (first + 1)..<last {
            let meters = RouteGeometry.distanceMeters(from: start, to: route[index].clCoordinate)
            if meters > farthest, HikeLinkPolyline.position(of: route[index], factor: coordinateFactor) != spot {
                turn = index
                farthest = meters
            }
        }
        return turn.map { [first, $0, last] } ?? [first, last]
    }

    /// The line's two ends, and the `anchors` of each of `pieces` by how far
    /// was walked along it, longest first and equal lengths in route order,
    /// until the next would take more than `maxPoints`: it and every piece
    /// after it give way. In ascending order.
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
        // Flags rather than a set: a set's difference walks the whole set,
        // once a piece, and a line of forty thousand runs took seconds.
        var isKept = [Bool](repeating: false, count: route.count)
        isKept[0] = true
        isKept[route.count - 1] = true
        var keptCount = 2
        for piece in ranked {
            // A piece's anchors are distinct points, so each one not yet
            // kept adds one.
            let added = anchors[piece].count { !isKept[$0] }
            guard keptCount + added <= maxPoints else { break }
            for index in anchors[piece] { isKept[index] = true }
            keptCount += added
        }
        return isKept.indices.filter { isKept[$0] }
    }

    /// The points of `route` at `indices`, which ascend, each opening a new
    /// stretch where a pause lies between it and the point kept before it:
    /// a piece left out never joins the two either side of it.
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

    /// Each point's height in decimetres, its gaps filled, or none for a
    /// line without a height the reader would take.
    static func decimeters(of route: [RouteCoordinate], along distances: [Double]) -> [Int] {
        let heights = route.map { point in
            point.elevation.flatMap { heightRange.contains($0) ? $0 : nil }
        }
        return filled(heights, along: distances).map { Int(($0 * decimetersPerMeter).rounded()) }
    }

    private static let decimetersPerMeter = 10.0

    /// Each point's time in whole seconds from the line's first time, its
    /// gaps filled and never going backwards, or none for a line whose clock
    /// does not run forwards from its first time to its last.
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

    /// How far along `route` each point is, a pause adding nothing — the
    /// rule every sum along a stored line follows
    /// (``RouteCoordinate/legMeters(from:)``).
    static func distances(along route: [RouteCoordinate]) -> [Double] {
        var total = 0.0
        return route.indices.map { index in
            if index > 0 { total += route[index].legMeters(from: route[index - 1]) }
            return total
        }
    }

    /// `values` with each `nil` filled: between two values in proportion to
    /// `distances`, and before the first and after the last with that one.
    /// None when there is no value to fill from.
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

/// Google's encoded-polyline algorithm, as a link's document uses it: for
/// the coordinates at six decimals, and on its own for a stream of whole
/// numbers.
///
/// Each value is written as its difference from the one before it in the
/// same dimension (latitude from latitude, longitude from longitude, the
/// first from zero), zig-zagged so a small negative is a small positive, and
/// cut into five-bit digits from the low end, each but the last carrying
/// `0x20`, each written 63 above itself. ``CommunityRouteOutline`` writes the
/// same algorithm at five decimals.
nonisolated enum HikeLinkPolyline {
    /// `route`'s coordinates, each at its ``position(of:factor:)``.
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

    /// Where `point` is written: each degree multiplied by `factor` and
    /// rounded. Two points at one position are one spot to the reader.
    static func position(of point: RouteCoordinate, factor: Double) -> (latitude: Int, longitude: Int) {
        (Int((point.latitude * factor).rounded()), Int((point.longitude * factor).rounded()))
    }

    /// `values` as one stream.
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

    /// One difference, zig-zagged and cut into digits. Every digit is
    /// printable ASCII by construction, so the scalar cannot fail.
    private static func append(_ difference: Int, to text: inout String) {
        var remaining = difference < 0 ? ~(difference << 1) : difference << 1
        while remaining >= continuation {
            text.unicodeScalars.append(UnicodeScalar(UInt8((continuation | (remaining & digitMask)) + offset)))
            remaining >>= digitBits
        }
        text.unicodeScalars.append(UnicodeScalar(UInt8(remaining + offset)))
    }
}
