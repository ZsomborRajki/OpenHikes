//
//  CommunityRouteOutline.swift
//  OpenHikes
//
//  A published route thinned to about a kilobyte, so that it can travel with
//  the list that found it: a page of full routes is tens of megabytes.
//
//  **It is a drawing and never a hike.** Elevation, times, provenance and
//  pauses are dropped, and the line keeps its shape only to within the
//  tolerance. Nothing computes a statistic from one or imports one.
//
//  Encoded as Google's polyline text at five decimal places, about a meter,
//  which is finer than the thinning. Text, because a value somebody can read
//  and copy in the CloudKit Console is one they can check.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

/// The compact form of a published route: what the map draws before a hike is
/// opened, and what the submission carries so that it can.
nonisolated enum CommunityRouteOutline {
    /// The most points an outline may carry. Enough that switchbacks still read
    /// as switchbacks at the zoom a browse happens at. The map's tap hit-test
    /// is sized against it too: a tap projects every point of every drawn line.
    /// See ``RouteHitTest``.
    static let maximumPoints = 128

    /// Where simplification starts, in meters: less than the drawn line's width
    /// at any zoom that shows a whole route.
    static let initialToleranceMeters: Double = 8

    /// Where the doubling stops: once round the world, where only the two
    /// endpoints are left. So ``simplified(_:maximumPoints:)`` always ends.
    private static let maximumToleranceMeters: Double = 40_075_000

    /// Five decimal places, about a meter.
    private static let precision: Double = 1e5

    /// The lowest scalar the encoding uses, the highest, and how a digit is
    /// split. All of it is the format's.
    private static let asciiOffset: UInt32 = 63
    private static let asciiMaximum: UInt32 = 126
    private static let continuationBit: Int = 0x20
    private static let digitMask: Int = 0x1f
    private static let digitBits: Int = 5
    /// The most digits one coordinate can need: six five-bit digits cover the
    /// thirty bits a whole-world delta takes.
    private static let maximumDigits = 6

    // MARK: - Making one

    /// `route` thinned to the point budget and encoded, or `nil` for a route
    /// with no line in it. Not an empty string: a missing field is what a hike
    /// without an outline has.
    static func encoded(_ route: [RouteCoordinate]) -> String? {
        let outline = simplified(route)
        guard outline.count >= 2 else { return nil }
        return encode(outline)
    }

    /// `route` with everything that does not change its shape taken out:
    /// Ramer–Douglas–Peucker, with the tolerance doubled until the result fits
    /// ``maximumPoints``. A stride over the points would drop a hairpin that a
    /// coarser tolerance keeps.
    static func simplified(
        _ route: [RouteCoordinate],
        maximumPoints: Int = Self.maximumPoints
    ) -> [CLLocationCoordinate2D] {
        let points = route.map(\.clCoordinate).filter { CLLocationCoordinate2DIsValid($0) }
        guard points.count > 2 else { return points }
        guard points.count > maximumPoints else { return points }

        var tolerance = initialToleranceMeters
        var outline = simplify(points, toleranceMeters: tolerance)
        while outline.count > maximumPoints, tolerance < maximumToleranceMeters {
            tolerance *= 2
            outline = simplify(points, toleranceMeters: tolerance)
        }
        return outline
    }

    // MARK: - Reading one back

    /// The line `encoded` describes, or an empty array for anything that is not
    /// one.
    ///
    /// This is a field of a public record, so it can be a broken paste or
    /// something a modified client wrote. The answer to all of it is no line: a
    /// digit run that never ends, half a pair, a coordinate outside the world,
    /// since one bad delta moves every point after it, and more than
    /// ``maximumPoints`` points. An overlong line is refused and not cut,
    /// because a cut one would show a trail that stops in the middle.
    static func decoded(_ encoded: String) -> [CLLocationCoordinate2D] {
        var scalars = Array(encoded.unicodeScalars)[...]
        var latitude = 0
        var longitude = 0
        var coordinates: [CLLocationCoordinate2D] = []
        coordinates.reserveCapacity(maximumPoints)

        while !scalars.isEmpty {
            // Before the pair is read, so that a string of any length costs
            // only the budget.
            guard coordinates.count < maximumPoints else { return [] }
            guard let latitudeDelta = nextValue(&scalars),
                  let longitudeDelta = nextValue(&scalars)
            else { return [] }
            latitude += latitudeDelta
            longitude += longitudeDelta
            let coordinate = CLLocationCoordinate2D(
                latitude: Double(latitude) / precision,
                longitude: Double(longitude) / precision
            )
            guard CLLocationCoordinate2DIsValid(coordinate) else { return [] }
            coordinates.append(coordinate)
        }
        return coordinates
    }

    /// The same, as route points. Elevation and time are absent and not zero,
    /// which would be a measurement.
    static func decodedRoute(_ encoded: String) -> [RouteCoordinate] {
        decoded(encoded).map(RouteCoordinate.init)
    }
}

// MARK: - Ramer–Douglas–Peucker

// `nonisolated` on the extension, because an unannotated one is main-actor
// isolated and the callers are not. The trail maker reduces a line drawn with a
// finger by this rule too (``TrailStrokeGeometry``).
nonisolated extension CommunityRouteOutline {
    /// `points` thinned by ``LineThinning``, each measured by
    /// ``segmentDistanceMeters(of:from:to:)``.
    static func simplify(
        _ points: [CLLocationCoordinate2D],
        toleranceMeters: Double
    ) -> [CLLocationCoordinate2D] {
        LineThinning.thinned(points, tolerance: toleranceMeters) { segmentDistanceMeters(of: $0, from: $1, to: $2) }
    }

    /// How far `point` lies from the segment between `start` and `end`, in
    /// meters: from the nearest point *on the segment*, not on the line through
    /// it.
    ///
    /// The perpendicular to the infinite line, which the textbook uses, puts
    /// the turnaround of an out-and-back zero meters off, and the outline would
    /// stop where the hiker turned for home.
    static func segmentDistanceMeters(
        of point: CLLocationCoordinate2D,
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D
    ) -> Double {
        RouteGeometry.project(point, onSegmentFrom: start, to: end).offRouteMeters
    }
}

// MARK: - The text format

nonisolated private extension CommunityRouteOutline {
    static func encode(_ points: [CLLocationCoordinate2D]) -> String {
        var digits = ""
        digits.reserveCapacity(points.count * 8)
        var latitude = 0
        var longitude = 0
        for point in points {
            let scaledLatitude = Int((point.latitude * precision).rounded())
            let scaledLongitude = Int((point.longitude * precision).rounded())
            // Deltas, which is why this is small: consecutive points differ in
            // the last two or three digits.
            append(value: scaledLatitude - latitude, to: &digits)
            append(value: scaledLongitude - longitude, to: &digits)
            latitude = scaledLatitude
            longitude = scaledLongitude
        }
        return digits
    }

    /// One signed value, zig-zagged and split into five-bit digits. Scalars are
    /// built from `UInt8`, whose initializer cannot fail.
    static func append(value: Int, to digits: inout String) {
        // Zig-zag: the sign moves into the low bit, so that a small negative
        // number stays small.
        var remaining = value < 0 ? ~(value << 1) : value << 1
        while remaining >= continuationBit {
            let digit = (continuationBit | (remaining & digitMask)) + Int(asciiOffset)
            digits.unicodeScalars.append(UnicodeScalar(UInt8(digit)))
            remaining >>= digitBits
        }
        digits.unicodeScalars.append(UnicodeScalar(UInt8(remaining + Int(asciiOffset))))
    }

    /// The next signed value, or `nil` for a run with no last digit or a scalar
    /// the format never produces.
    static func nextValue(_ scalars: inout ArraySlice<UnicodeScalar>) -> Int? {
        var shift = 0
        var accumulated = 0
        while let scalar = scalars.first {
            scalars = scalars.dropFirst()
            guard scalar.value >= asciiOffset, scalar.value <= asciiMaximum else { return nil }
            // Longer than the format writes. See ``maximumDigits``.
            guard shift < digitBits * maximumDigits else { return nil }
            let digit = Int(scalar.value - asciiOffset)
            accumulated |= (digit & digitMask) << shift
            shift += digitBits
            guard digit & continuationBit != 0 else {
                // Undo the zig-zag.
                return accumulated & 1 != 0 ? ~(accumulated >> 1) : accumulated >> 1
            }
        }
        return nil
    }
}
