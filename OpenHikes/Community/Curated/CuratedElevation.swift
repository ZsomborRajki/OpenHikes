//
//  CuratedElevation.swift
//  OpenHikes
//
//  Heights for a line that has none: a curated route when it is opened
//  (OpenStreetMap had `ele` on zero of 1,725 geometry nodes measured), a
//  library hike without them (``HikeElevationFill``) and a trail being drawn
//  (``TrailDraftElevation``). They are the Copernicus DEM's, out of the
//  OpenHikes tile server's elevation squares: see ``ElevationSquareLibrary``.
//
//  What is sent is the names of the squares the line crosses, an eighth of a
//  degree each way, and never the hiker's position.
//
//  A route is read at no more than
//  ``CuratedElevationRequest/maximumShapePoints`` points and written on all of
//  them, each point between two readings taking the height its distance along
//  the line puts it at. Written on the sampled points alone, a long route lost
//  its *Elevation* colors, because ``RouteSteepness`` closes its window at
//  every point without a height.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared
import os

/// Where the heights come from. A protocol, because the conformance that
/// answers, ``ElevationSquareLibrary``, reaches the tile server and no suite
/// may.
nonisolated protocol CuratedElevationSourcing: Sendable {
    /// The height in meters at each coordinate, in the order asked. Throws
    /// rather than answering short, because a partial answer cannot be paired
    /// with its points. A point the source has no height for is `nan`, in its
    /// place.
    @concurrent
    func heights(at coordinates: [CLLocationCoordinate2D]) async throws -> [Double]
}

/// Which points of a route are asked about.
nonisolated enum CuratedElevationRequest {
    /// The most points one request asks about, pause ends included. Two hundred
    /// is a height every hundred meters on a twenty-kilometer trail, about the
    /// longest a curated route can be.
    static let maximumShapePoints = 200

    /// Evenly spaced indexes into a route of `count` points, always including
    /// the first and the last: a series that stops short draws a chart whose
    /// x-axis disagrees with the route's length.
    static func sampleIndexes(count: Int, limit: Int = maximumShapePoints) -> [Int] {
        decimatedIndices(count: count, maxPoints: limit)
    }

    /// The indexes to ask about for `route`, never more than `limit`: both ends
    /// of every leg a pause opened, and the rest spread evenly over the other
    /// points.
    ///
    /// A paused leg is not trail (``RouteBoundary``) and no height is
    /// interpolated across one, so each walked stretch needs heights at its own
    /// ends. They come out of the request, not on top of it.
    ///
    /// **At most half the request goes to pause ends.** A GPX file opens a
    /// pause with every `<trkseg>`, and nothing bounds how many it holds: given
    /// the whole request, they would place the readings by how the file was
    /// split. A route with more is asked ``sampleIndexes(count:limit:)``, and a
    /// stretch no reading lands on is left without heights.
    static func sampleIndexes(of route: [RouteCoordinate], limit: Int = maximumShapePoints) -> [Int] {
        let spread = sampleIndexes(count: route.count, limit: limit)
        // A route asked about whole has every pause's ends in it already.
        guard spread.count < route.count else { return spread }
        let pauseEnds = Set(route.trailRuns.pausedLegs.flatMap { [$0, $0 + 1] })
        guard !pauseEnds.isEmpty, pauseEnds.count <= limit / 2 else { return spread }
        // Spread over the points that are no pause's end, so none is asked
        // about twice and the request comes to `limit` exactly.
        return decimatedIndices(count: route.count, maxPoints: limit, keeping: pauseEnds)
    }
}

/// Why a height request produced nothing usable. Never shown to a hiker: a hike
/// with no heights draws no chart.
nonisolated enum CuratedElevationFailure: LogOnlyError, Equatable {
    /// The line crosses more squares than one request reads: see
    /// ``ElevationSquareLibrary/maximumSquaresPerRequest``.
    case tooLong
    /// No elevation archive this build reads, or a launch that reaches no
    /// server, as every suite's.
    case uncovered
    /// A square the line needs could not be read, or was not a square.
    case unreachable
}

/// A route's heights, at the points that were asked about.
///
/// Apart from the route, because the trail maker has to say later, possibly
/// many edits on, whether the line it saves is still the one these were read
/// for. The coordinates answer that, and are compared exactly: they are the
/// route's own values, copied.
nonisolated struct RouteHeightSamples: Equatable, Sendable {
    /// How many points the route had when these were read. A route of another
    /// length is another question, and ``indexes`` may be out of bounds for it.
    let routePointCount: Int
    /// The indexes asked about, ascending, both ends included.
    let indexes: [Int]
    /// The route's points at those indexes, as they were sent.
    let coordinates: [RouteCoordinate]
    /// The height in meters at each, in the same order.
    let heights: [Double]

    /// What the sampled heights add up to. The same as for the filled route: a
    /// point ``interpolating(_:)`` adds lies on the straight run between two
    /// readings.
    ///
    /// Read by the trail maker alone, whose lines have no pause. On a route
    /// with more pauses than the request reads the ends of, the run would go on
    /// across one.
    var summary: RouteElevationSummary {
        var accumulator = ElevationAccumulator()
        for (coordinate, height) in zip(coordinates, heights) {
            var reading = coordinate
            reading.elevation = height
            accumulator.record(reading)
        }
        return RouteElevationSummary(accumulator)
    }

    /// Whether `route` is still the route these heights were read for.
    func describes(_ route: [RouteCoordinate]) -> Bool {
        guard route.count == routePointCount, indexes.count == coordinates.count else { return false }
        return zip(indexes, coordinates).allSatisfy { index, sampled in
            route[index].latitude == sampled.latitude
                && route[index].longitude == sampled.longitude
        }
    }

    /// `route` with a height on every point between the first and last that
    /// were read, interpolated by distance along the line, or `route` untouched
    /// when it is not the one they were read for.
    ///
    /// **Never towards a reading that is not a number**: that is ground the
    /// source has no height for, and a run across it would be a grade nobody
    /// measured. The points between keep none. ``samples(of:)`` declines such a
    /// line, so this guards a caller that builds its own samples.
    ///
    /// **Never across a pause.** A cable car's climb, joined to the readings
    /// either side, would put its grade on level ground. Where a pause falls
    /// between two readings, each walked stretch holds the reading nearest it
    /// on its own side, and one with no reading gets no height.
    func interpolating(_ route: [RouteCoordinate]) -> [RouteCoordinate] {
        guard describes(route) else { return route }
        var filled = route
        let readings = Array(zip(indexes, heights))
        for reading in readings where reading.1.isFinite {
            filled[reading.0].elevation = reading.1
        }
        let pausedLegs = route.trailRuns.pausedLegs
        for (start, end) in readings.adjacentPairs() where end.0 - start.0 > 1 {
            // The paused legs between the two readings, in order: leg `start.0`
            // is the first out of the one before, and `end.0 - 1` the last into
            // the one after.
            let first = pausedLegs.partitioningIndex { $0 >= start.0 }
            let past = pausedLegs.partitioningIndex { $0 >= end.0 }
            if first < past {
                if start.1.isFinite {
                    for index in (start.0 + 1)..<(pausedLegs[first] + 1) { filled[index].elevation = start.1 }
                }
                if end.1.isFinite {
                    for index in (pausedLegs[past - 1] + 1)..<end.0 { filled[index].elevation = end.1 }
                }
                continue
            }
            guard start.1.isFinite, end.1.isFinite else { continue }
            // `along[k]` is the distance from the first reading to
            // `route[start.0 + k]`.
            let along = route[start.0...end.0].adjacentPairs().reductions(0) { total, pair in
                total + pair.1.legMeters(from: pair.0)
            }
            let total = along[along.count - 1]
            let steps = Double(end.0 - start.0)
            for offset in 1..<(end.0 - start.0) {
                let fraction = total > 0 ? along[offset] / total : Double(offset) / steps
                filled[start.0 + offset].elevation = start.1 + (end.1 - start.1) * fraction
            }
        }
        return filled
    }
}

nonisolated private let elevationLogger = Logger(subsystem: "OpenHikes", category: "Community")

nonisolated extension CuratedElevationSourcing {
    /// The heights at the points `route` samples down to, or `nil` when the
    /// squares could not answer. A failure here draws no chart, and fails
    /// nothing else on the screen.
    ///
    /// One reading that is not a number costs the whole answer: heights joined
    /// across withheld ground are a grade nobody measured, and a saved hike
    /// would keep it.
    ///
    /// A launch with no archive and a line over withheld ground are logged at
    /// `info`, because the maker asks again each time a drawing settles, and at
    /// `error` they would bury the failures worth reading.
    func samples(of route: [RouteCoordinate]) async -> RouteHeightSamples? {
        let indexes = CuratedElevationRequest.sampleIndexes(of: route)
        guard indexes.count > 1 else { return nil }
        let coordinates = indexes.map { route[$0] }
        do {
            let heights = try await heights(at: coordinates.map(\.clCoordinate))
            guard heights.count == coordinates.count, heights.allSatisfy(\.isFinite) else {
                elevationLogger.info("No heights for a route: it crosses ground the elevation squares have none for.")
                return nil
            }
            return RouteHeightSamples(
                routePointCount: route.count,
                indexes: indexes,
                coordinates: coordinates,
                heights: heights
            )
        } catch CuratedElevationFailure.uncovered {
            elevationLogger.info("No heights for a route: this launch reads no elevation squares.")
            return nil
        } catch {
            elevationLogger.error(
                """
                No heights for a route: \(error.publicLogText, privacy: .public). \
                It is drawn without a profile.
                """
            )
            return nil
        }
    }

    /// `route` with a height on every point, or exactly as it came when the
    /// squares could not answer.
    func filled(_ route: [RouteCoordinate]) async -> [RouteCoordinate] {
        guard let samples = await samples(of: route) else { return route }
        return samples.interpolating(route)
    }
}

/// A source that answers nothing, for the launches that must not ask.
nonisolated struct DormantElevationSource: CuratedElevationSourcing {
    @concurrent
    func heights(at coordinates: [CLLocationCoordinate2D]) async throws -> [Double] {
        throw CuratedElevationFailure.uncovered
    }
}
