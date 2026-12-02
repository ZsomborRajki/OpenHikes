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

import Foundation
import OpenHikesData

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
    /// `route` with every `stride`th point kept, and the last.
    ///
    /// A pause on a point left out moves to the next point kept, so thinning
    /// never joins two stretches the hiker walked apart.
    static func thinned(_ route: [RouteCoordinate], keepingEvery stride: Int) -> [RouteCoordinate] {
        guard stride > 1, route.count > 2 else { return route }
        var kept: [RouteCoordinate] = []
        kept.reserveCapacity(route.count / stride + 2)
        var pendingPause = false
        for (index, point) in route.enumerated() {
            pendingPause = pendingPause || point.isPauseBoundary
            guard index.isMultiple(of: stride) || index == route.count - 1 else { continue }
            var keptPoint = point
            if pendingPause, !kept.isEmpty { keptPoint.boundary = .paused }
            kept.append(keptPoint)
            pendingPause = false
        }
        return kept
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
    /// `route`'s coordinates, each degree multiplied by `factor` and rounded.
    static func coordinates(_ route: [RouteCoordinate], factor: Double) -> String {
        var text = ""
        text.unicodeScalars.reserveCapacity(route.count * 8)
        var previousLatitude = 0
        var previousLongitude = 0
        for point in route {
            let latitude = Int((point.latitude * factor).rounded())
            let longitude = Int((point.longitude * factor).rounded())
            append(latitude - previousLatitude, to: &text)
            append(longitude - previousLongitude, to: &text)
            previousLatitude = latitude
            previousLongitude = longitude
        }
        return text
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
