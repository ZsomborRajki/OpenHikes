//
//  WalkShareRouteShape.swift
//  OpenHikes
//
//  The trail as a drawing rather than a map: its walked runs fitted into a
//  unit square, with the stretches the walk covered in the same square.
//  Fitted once, so the box can be drawn at any size.
//
//  Its bounds are `TileBoundingBox`'s rather than a `min`/`max` of the
//  longitudes, for a trail across the antimeridian.
//

import CoreGraphics
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct WalkShareRouteShape: Equatable, Sendable {
    /// The whole trail, in a unit square: centered, the longer side spanning
    /// 0…1, y growing southwards. One line per walked run, and nothing across a
    /// pause.
    let trail: [[CGPoint]]
    /// The covered stretches, in the trail's square.
    let walked: [[CGPoint]]

    static let empty = Self(trail: [], walked: [])

    /// Below this a point is not drawn: a thousandth of a 200-point box's side
    /// is a fifth of a point.
    static let minimumStep: CGFloat = 0.002
    private static let minimumCosLatitude = 0.15

    /// Fits `trail`'s walked runs and `walked` into one unit square,
    /// equirectangular around the middle latitude: there is no map for it to
    /// line up with.
    ///
    /// - Parameter runs: `trail` cut at its pauses, or `nil` for a line that
    ///   was never paused.
    init(fitting trail: [CLLocationCoordinate2D], walked: [[CLLocationCoordinate2D]], cutAt runs: TrailRuns? = nil) {
        // Runs counted on another line would cut this one in the wrong places.
        let cut = runs.flatMap { $0.pointCount == trail.count ? $0 : nil }
            ?? TrailRuns(pointCount: trail.count, pauseIndices: [])
        let lines = cut.walkedRuns.map { trail[$0] }
        guard let bounds = TileBoundingBox(route: Array(lines.joined())) else {
            self = .empty
            return
        }
        // A trail near a pole must not divide its width by nothing.
        let cosLatitude = max(cos((bounds.southLat + bounds.northLat) / 2 * .pi / 180), Self.minimumCosLatitude)
        let width = bounds.lonSpan * cosLatitude
        let height = bounds.northLat - bounds.southLat
        // From the middle of the span, not its west edge: a walked point a hair
        // west of the box is then not a lap of the globe east.
        let middleLongitude = bounds.westLon + bounds.lonSpan / 2
        let span = max(width, height)
        // A trail with no extent at all is a point in the middle of the box.
        let scale = span > 0 ? 1 / span : 0
        let originX = (1 - width * scale) / 2
        let originY = (1 - height * scale) / 2

        func fit(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
            CGPoint(
                x: originX + (RouteGeometry.normalizedLongitudeDelta(coordinate.longitude - middleLongitude)
                    + bounds.lonSpan / 2) * cosLatitude * scale,
                y: originY + (bounds.northLat - coordinate.latitude) * scale
            )
        }

        self.init(
            trail: lines.map { Self.thinned($0.map(fit), minimumStep: Self.minimumStep) },
            walked: walked.map { Self.thinned($0.map(fit), minimumStep: Self.minimumStep) }.filter { $0.count > 1 }
        )
    }

    init(trail: [[CGPoint]], walked: [[CGPoint]]) {
        self.trail = trail
        self.walked = walked
    }

    /// `points` without the ones closer than `minimumStep` to the last one
    /// kept, always keeping both ends.
    static func thinned(_ points: [CGPoint], minimumStep: CGFloat) -> [CGPoint] {
        guard points.count > 2, let last = points.last else { return points }
        var kept = [points[0]]
        kept.reserveCapacity(points.count)
        for point in points.dropFirst().dropLast() {
            guard let previous = kept.last else { continue }
            if hypot(point.x - previous.x, point.y - previous.y) >= minimumStep {
                kept.append(point)
            }
        }
        kept.append(last)
        return kept
    }
}
