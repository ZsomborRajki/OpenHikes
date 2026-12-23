//
//  Mercator.swift
//  OpenHikesShared
//
//  Spherical Web Mercator, the projection every raster map in this app is
//  drawn in. The only implementation, so the app and the widget cannot
//  project a coordinate two ways: `SlippyTileMath` and `TrailBasemap` are
//  written in terms of it.
//
//  Coordinates here are *unit* Mercator: the whole world is `0...1` on both
//  axes, x growing east from the antimeridian and y growing **south**, as
//  image coordinates do.
//

import Foundation

public enum Mercator {
    /// The latitude where the projection's world becomes exactly square.
    /// Mercator can't represent the poles, so every implementation clips here.
    public static let latitudeLimit = 85.0511287798066

    /// Ground meters spanned by one unit at the equator.
    public static let equatorialCircumferenceMeters = 40_075_016.686

    /// Longitude → unit x. Deliberately *not* clamped to ±180: longitude is
    /// cyclic, so a caller that indexes a tile grid wraps the result itself.
    public static func unitX(longitude: Double) -> Double {
        (longitude + 180) / 360
    }

    /// `unitX` brought back inside `0..<1`. Non-finite input is returned
    /// untouched.
    public static func wrappedUnitX(_ unitX: Double) -> Double {
        guard unitX.isFinite else { return unitX }
        let wrapped = unitX - floor(unitX)
        // A tiny negative x rounds up to exactly 1 here: the same meridian as
        // 0, but outside the half-open range.
        return wrapped < 1 ? wrapped : 0
    }

    /// Distance from `start` to `end` in unit x, signed, the short way round:
    /// `-0.5..<0.5`. Plain subtraction is wrong for a route that crosses ±180°.
    public static func unitXOffset(from start: Double, to end: Double) -> Double {
        let delta = wrappedUnitX(end - start)
        return delta < 0.5 ? delta : delta - 1
    }

    /// Latitude → unit y, clamped: the projection has no answer beyond the
    /// limit.
    public static func unitY(latitude: Double) -> Double {
        let clampedLatitude = latitude.clamped(to: -latitudeLimit...latitudeLimit)
        let sinLatitude = sin(clampedLatitude * .pi / 180)
        // The textbook `(1 - ln(tan φ + sec φ) / π) / 2` in its sine form,
        // which has no pole to step on partway through.
        let y = 0.5 - log((1 + sinLatitude) / (1 - sinLatitude)) / (4 * .pi)
        // At the limit the arithmetic lands a few ulps outside `0...1`, which
        // `floor` at deep zoom turns into tile row -1.
        return y.clamped(to: 0...1)
    }

    public static func unitPoint(latitude: Double, longitude: Double) -> (x: Double, y: Double) {
        (x: unitX(longitude: longitude), y: unitY(latitude: latitude))
    }

    public static func longitude(unitX: Double) -> Double {
        unitX * 360 - 180
    }

    public static func latitude(unitY: Double) -> Double {
        let n = .pi - 2 * .pi * unitY
        return 180 / .pi * atan(sinh(n))
    }

    /// Ground meters spanned by one unit at `latitude`, on either axis: the
    /// projection is conformal.
    public static func metersPerUnit(atLatitude latitude: Double) -> Double {
        let clampedLatitude = latitude.clamped(to: -latitudeLimit...latitudeLimit)
        return equatorialCircumferenceMeters * cos(clampedLatitude * .pi / 180)
    }

    /// Whether a coordinate is representable without clamping: the check to run
    /// at the app's edges, so nothing downstream has to.
    public static func isRepresentable(latitude: Double, longitude: Double) -> Bool {
        (-latitudeLimit...latitudeLimit).contains(latitude) && (-180...180).contains(longitude)
    }
}
