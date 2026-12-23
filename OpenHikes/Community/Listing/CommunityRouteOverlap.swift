//
//  CommunityRouteOverlap.swift
//  OpenHikes
//
//  Whether two routes are the same walk, asked as *coverage*: how much of the
//  route about to be published lies on ground the other one already covers.
//
//  Asymmetric on purpose. A short walk along the start of a published traverse
//  is a duplicate of part of it, and the traverse is no duplicate of the short
//  walk. Intersection over union would call the two unrelated.
//
//  Points of the new route are tested against a grid of the old one, because
//  point against point is 400 million distances for two routes of 20,000. The
//  old route is *densified* first, so that a file with a point every 200 m
//  still covers a walk down the middle of it.
//
//  A leg the recording was paused across is never densified, because nobody
//  walked it (``RouteBoundary``): a drive between two pieces would cover a
//  different hike along that road.
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated enum CommunityRouteOverlap {
    /// How far off a line a point may be and still count as on it. Wide,
    /// because it has to absorb how two recordings of one path differ: opposite
    /// sides of a track, a switchback cut on one pass, two traces wandering
    /// through a wood. Too tight and nothing is ever found, which nobody would
    /// notice.
    static let toleranceMeters: Double = 40

    /// How much of a route has to be covered ground before it is a duplicate.
    /// Two walks from one car park share an approach, and a there-and-back
    /// shares more with the loop it is half of. Both are still worth telling
    /// apart.
    static let duplicateFraction: Double = 0.8

    /// At most this many points of the new route are tested, evenly spaced
    /// through it.
    static let sampleLimit = 400

    /// A ceiling on the densified index, so that a pathological pair cannot
    /// stall the sheet that asks. Past it the check finds less overlap, which
    /// is the safe direction.
    static let indexLimit = 200_000

    /// The share of `route` that lies within ``toleranceMeters`` of `other`.
    static func coverage(of route: [RouteCoordinate], by other: [RouteCoordinate]) -> Double {
        guard !route.isEmpty, !other.isEmpty else { return 0 }
        let sampled = sample(route, limit: sampleLimit)
        guard !sampled.isEmpty else { return 0 }

        // The common case: two walks in different valleys, which would
        // otherwise pay for an index.
        guard boxesMeet(sampled, other) else { return 0 }

        let origin = other[0].clCoordinate
        let index = grid(of: other, origin: origin)
        guard !index.isEmpty else { return 0 }

        let matched = sampled.reduce(into: 0) { total, point in
            if isCovered(point.clCoordinate, origin: origin, by: index) { total += 1 }
        }
        return Double(matched) / Double(sampled.count)
    }

    /// Whether `route` retraces `other` closely enough to be a second listing
    /// of one trail.
    static func isDuplicate(_ route: [RouteCoordinate], of other: [RouteCoordinate]) -> Bool {
        coverage(of: route, by: other) >= duplicateFraction
    }
}

// MARK: - The grid

nonisolated private extension CommunityRouteOverlap {
    /// A cell is one tolerance across, so a point's own cell and the eight
    /// around it hold everything within the tolerance of it.
    struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    static func cell(x: Double, y: Double) -> Cell {
        Cell(
            x: Int((x / toleranceMeters).rounded(.down)),
            y: Int((y / toleranceMeters).rounded(.down))
        )
    }

    /// Local offsets of `route`, densified along each piece the pauses leave,
    /// by cell. Every fix is indexed and no paused leg is.
    static func grid(
        of route: [RouteCoordinate],
        origin: CLLocationCoordinate2D
    ) -> [Cell: [(x: Double, y: Double)]] {
        var index: [Cell: [(x: Double, y: Double)]] = [:]
        var count = 0

        func add(_ offset: (x: Double, y: Double)) {
            index[cell(x: offset.x, y: offset.y), default: []].append(offset)
            count += 1
        }

        for piece in route.trailRuns.pieces {
            var previous: (x: Double, y: Double)?
            for coordinate in route[piece] {
                guard count < indexLimit else { return index }
                let offset = RouteGeometry.localOffset(from: origin, to: coordinate.clCoordinate)
                if let previous {
                    // As many points as it takes for no two to be more than
                    // half a tolerance apart.
                    let span = hypot(offset.x - previous.x, offset.y - previous.y)
                    let steps = Int((span / (toleranceMeters / 2)).rounded(.up))
                    if steps > 1 {
                        for step in 1..<steps where count < indexLimit {
                            let fraction = Double(step) / Double(steps)
                            add((
                                x: previous.x + (offset.x - previous.x) * fraction,
                                y: previous.y + (offset.y - previous.y) * fraction
                            ))
                        }
                    }
                }
                add(offset)
                previous = offset
            }
        }
        return index
    }

    static func isCovered(
        _ coordinate: CLLocationCoordinate2D,
        origin: CLLocationCoordinate2D,
        by index: [Cell: [(x: Double, y: Double)]]
    ) -> Bool {
        let offset = RouteGeometry.localOffset(from: origin, to: coordinate)
        let home = cell(x: offset.x, y: offset.y)
        for dx in -1...1 {
            for dy in -1...1 {
                guard let bucket = index[Cell(x: home.x + dx, y: home.y + dy)] else { continue }
                for candidate in bucket
                where hypot(candidate.x - offset.x, candidate.y - offset.y) <= toleranceMeters {
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - Sampling and bounds

nonisolated private extension CommunityRouteOverlap {
    /// At most `limit` points, evenly spaced through `route`, always with the
    /// first and the last: the ends are where two walks most often differ.
    static func sample(_ route: [RouteCoordinate], limit: Int) -> [RouteCoordinate] {
        guard route.count > limit else { return route }
        let step = Double(route.count - 1) / Double(limit - 1)
        return (0..<limit).map { route[Int((Double($0) * step).rounded())] }
    }

    /// Whether the two bounding boxes come within a tolerance of each other. It
    /// may only ever err towards yes: a pair let through costs one pass over
    /// the grid, and one refused is a duplicate missed.
    ///
    /// So it pads by the tolerance as the grid measures it, and east–west at
    /// the most poleward latitude either box reaches, where a degree of
    /// longitude is shortest.
    ///
    /// Longitude is a circle, so the shorter gap of the two ways round counts.
    /// A route with a leg across the antimeridian is densified onto ground
    /// outside its own box, so it meets everything east–west and the grid
    /// decides.
    static func boxesMeet(_ route: [RouteCoordinate], _ other: [RouteCoordinate]) -> Bool {
        let first = box(of: route)
        let second = box(of: other)

        let latitudePadding = toleranceMeters / gridMetersPerDegree(latitudeAt: 0)
        guard first.minLatitude - latitudePadding <= second.maxLatitude,
              second.minLatitude - latitudePadding <= first.maxLatitude
        else { return false }

        guard !first.crossesAntimeridian, !second.crossesAntimeridian else { return true }
        let poleward = [first.minLatitude, first.maxLatitude, second.minLatitude, second.maxLatitude]
            .map { min(abs($0), 90) }
            .max() ?? 90
        let longitudePadding = toleranceMeters / gridMetersPerDegree(longitudeAt: poleward)
        let directGap = max(0, second.minLongitude - first.maxLongitude, first.minLongitude - second.maxLongitude)
        let wrappedGap = 360 - max(first.maxLongitude - second.minLongitude, second.maxLongitude - first.minLongitude)
        return min(directGap, wrappedGap) <= longitudePadding
    }

    /// Meters in a degree of latitude, as the grid counts them.
    static func gridMetersPerDegree(latitudeAt latitude: Double) -> Double {
        RouteGeometry.localOffset(
            from: CLLocationCoordinate2D(latitude: latitude, longitude: 0),
            to: CLLocationCoordinate2D(latitude: latitude + 1, longitude: 0)
        ).y
    }

    /// Meters in a degree of longitude at `latitude`, as the grid counts them.
    /// Next to nothing at a pole, which pads the box the whole way round.
    static func gridMetersPerDegree(longitudeAt latitude: Double) -> Double {
        RouteGeometry.localOffset(
            from: CLLocationCoordinate2D(latitude: latitude, longitude: 0),
            to: CLLocationCoordinate2D(latitude: latitude, longitude: 1)
        ).x
    }

    struct Box {
        let minLatitude: Double
        let maxLatitude: Double
        let minLongitude: Double
        let maxLongitude: Double
        let crossesAntimeridian: Bool
    }

    static func box(of route: [RouteCoordinate]) -> Box {
        var minLatitude = Double.greatestFiniteMagnitude
        var maxLatitude = -Double.greatestFiniteMagnitude
        var minLongitude = Double.greatestFiniteMagnitude
        var maxLongitude = -Double.greatestFiniteMagnitude
        var crossesAntimeridian = false
        var previousLongitude: Double?
        for point in route {
            minLatitude = min(minLatitude, point.latitude)
            maxLatitude = max(maxLatitude, point.latitude)
            minLongitude = min(minLongitude, point.longitude)
            maxLongitude = max(maxLongitude, point.longitude)
            if let previousLongitude, abs(point.longitude - previousLongitude) > 180 {
                crossesAntimeridian = true
            }
            previousLongitude = point.longitude
        }
        return Box(
            minLatitude: minLatitude,
            maxLatitude: maxLatitude,
            minLongitude: minLongitude,
            maxLongitude: maxLongitude,
            crossesAntimeridian: crossesAntimeridian
        )
    }
}
