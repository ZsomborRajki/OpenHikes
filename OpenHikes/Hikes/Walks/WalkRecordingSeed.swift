//
//  WalkRecordingSeed.swift
//  OpenHikes
//
//  A walk along a trail, as the points a recording can begin with. A walk
//  keeps no fixes, so these are the trail's own line along the stretches it
//  covered, clocked from the walk's own figures.
//
//  - A run the walk did not reach from the one before opens with
//    ``RecordingPointFlags/resumed``, so nothing is counted across the gap. A
//    turn stays one line.
//  - The active time is shared out over the runs by length, and the rest goes
//    in the breaks, or as a wait at the first point. The first and last
//    points are stamped with the walk's own start and last match, to the
//    instant: ``LibraryTotals`` has why.
//  - The heights are the trail's.
//  - Every point is ``RecordingPointFlags/carried``, so the covered length
//    counts in full however tightly the line bends.
//  - The stretches do not say when each was walked: those going the way the
//    walk is going now are taken to be the last.
//

import Algorithms
import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated extension RecordingSeed {
    /// How good a fix a carried point says it was: an ordinary fix under open
    /// sky. The slack of a match would have the save's matcher look for the
    /// line on every path within that distance.
    static let carriedAccuracyMeters = 10.0

    /// The longest leg between two carried points, and the longest time: half
    /// of what the matcher calls a sparse leg. A longer one would be routed as
    /// ground the recording has no evidence across, and leave a section to
    /// check.
    static let maximumLegMeters = TrailMatcher.sparseDisplacement * sparseLegShare
    static let maximumLegSeconds = TrailMatcher.sparseInterval * sparseLegShare
    private static let sparseLegShare = 0.5

    /// The slowest pace the carried points are clocked at.
    ///
    /// The active clock runs on while a hiker is off the route, and shared out
    /// over the covered ground it would read as standing still. Time past this
    /// pace goes where a pause's does.
    ///
    /// Clear of ``MovingTimeAccumulator/stillnessRate`` rather than at it: that
    /// weighs net displacement, which falls short of the distance along a line
    /// that bends.
    static let slowestWalkingSpeed = MovingTimeAccumulator.stillnessRate * clearOfStillness
    private static let clearOfStillness = 1.5

    /// The least time a break takes: the save drops a point stamped like the
    /// last.
    static let minimumBreakSeconds: TimeInterval = 1

    private static let joinToleranceMeters = 1.0

    /// What `walk` covered, as the points a recording begins with, or `nil` for
    /// a walk that covered nothing. `profile` has to be the line the walk is
    /// along.
    static func carrying(_ walk: TrailWalkRecord, along profile: RouteProfile) -> Self? {
        let covered = runs(of: walk.coverage, along: profile)
        let meters = covered.reduce(0) { total, run in total + run.meters }
        guard meters > 0, let pacing = Pacing(of: walk, over: meters, breaks: covered.count - 1) else { return nil }

        var carried: [RecordingPoint] = []
        var time = walk.startedAt
        if pacing.wait > 0, let first = covered.first?.vertices.first {
            carried.append(point(first, at: time, opensRun: false))
            time += pacing.wait
        }
        for (index, run) in covered.enumerated() {
            if index > 0 { time += pacing.perBreak }
            let seconds = pacing.moving * run.meters / meters
            carried.append(contentsOf: points(along: run, from: time, taking: seconds, opensRun: !carried.isEmpty))
            time += seconds
        }
        // The sums above end a few ulps off the walk's last match, and the
        // recording's clock has to reach it exactly.
        if let last = carried.popLast() {
            carried.append(last.stamped(walk.lastActivityAt))
        }
        return Self(startedAt: walk.startedAt, points: carried)
    }
}

nonisolated private extension RecordingPoint {
    func stamped(_ date: Date) -> Self {
        Self(
            latitude: latitude,
            longitude: longitude,
            timestamp: date,
            horizontalAccuracy: horizontalAccuracy,
            elevation: elevation,
            course: course,
            speed: speed,
            flags: flags
        )
    }
}

// MARK: - The clock

/// How a walk's time, from its start to its last match, is shared out over
/// what it covered.
nonisolated private struct Pacing {
    let moving: TimeInterval
    let perBreak: TimeInterval
    /// Seconds at the first point before setting off, for a walk with no break
    /// to put its idle time in.
    let wait: TimeInterval

    private static let half = 0.5

    /// `nil` for a walk with no time between its start and its last match.
    init?(of walk: TrailWalkRecord, over meters: Double, breaks: Int) {
        let endedAt = walk.lastActivityAt
        let elapsed = endedAt.timeIntervalSince(walk.startedAt)
        guard elapsed > 0 else { return nil }
        let active = min(walk.activeSeconds(at: endedAt), elapsed)
        let walking = min(active > 0 ? active : elapsed, meters / RecordingSeed.slowestWalkingSpeed)
        let idle = elapsed - walking
        guard breaks > 0 else {
            wait = idle >= RecordingSeed.minimumBreakSeconds ? idle : 0
            moving = elapsed - wait
            perBreak = 0
            return
        }
        wait = 0
        let each = max(idle / Double(breaks), RecordingSeed.minimumBreakSeconds)
        if elapsed > each * Double(breaks) {
            perBreak = each
            moving = elapsed - each * Double(breaks)
        } else {
            // A clock too short for its breaks: half to them and half to the
            // runs, so every point is still later than the one before.
            perBreak = elapsed * Self.half / Double(breaks)
            moving = elapsed * Self.half
        }
    }
}

// MARK: - The line

nonisolated private struct Vertex {
    let coordinate: CLLocationCoordinate2D
    let elevation: Double?
}

/// One unbroken line the walk covered, in the order it was walked.
nonisolated private struct Run {
    var vertices: [Vertex]

    var meters: Double {
        RouteGeometry.lengthMeters(of: vertices.map(\.coordinate))
    }
}

nonisolated private struct Heights {
    let samples: [ElevationSample]

    func elevation(at distance: Double) -> Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if distance <= first.distanceMeters { return first.elevation }
        if distance >= last.distanceMeters { return last.elevation }
        let upper = samples.partitioningIndex { $0.distanceMeters >= distance }
        let below = samples[upper - 1]
        let above = samples[upper]
        let span = above.distanceMeters - below.distanceMeters
        guard span > 0 else { return above.elevation }
        return below.elevation + (above.elevation - below.elevation) * (distance - below.distanceMeters) / span
    }
}

nonisolated private extension RecordingSeed {
    /// The walk's stretches in the order they are taken to have been walked:
    /// the way the walk is going now last.
    static func stretches(of coverage: TrailWalkCoverage) -> [(range: ClosedRange<Double>, back: Bool)] {
        let out = coverage.walkedTowardsEnd.map { (range: $0, back: false) }
        // Walked back, so the furthest along the route came first.
        let back = coverage.walkedTowardsStart.reversed().map { (range: $0, back: true) }
        return coverage.direction == .towardsEnd ? back + out : out + back
    }

    /// The stretches as lines, each joined to the one before it where the walk
    /// reached it from there, and cut at the route's own pauses.
    static func runs(of coverage: TrailWalkCoverage, along profile: RouteProfile) -> [Run] {
        let heights = Heights(samples: profile.samples)
        var covered: [Run] = []
        var reached: Double?
        for stretch in stretches(of: coverage) {
            var pieces = lines(covering: stretch.range, along: profile, heights: heights)
            if stretch.back { pieces = pieces.reversed().map { $0.reversed() } }
            guard !pieces.isEmpty else { continue }
            let start = stretch.back ? stretch.range.upperBound : stretch.range.lowerBound
            if let reached, abs(reached - start) <= joinToleranceMeters, !covered.isEmpty {
                covered[covered.count - 1].vertices.append(contentsOf: pieces.removeFirst().dropFirst())
            }
            covered.append(contentsOf: pieces.map { Run(vertices: $0) })
            reached = stretch.back ? stretch.range.lowerBound : stretch.range.upperBound
        }
        return covered.filter { $0.meters > 0 }
    }

    /// The route between two distances, with the height at each point.
    static func lines(
        covering range: ClosedRange<Double>,
        along profile: RouteProfile,
        heights: Heights
    ) -> [[Vertex]] {
        // A paused leg has no length on the profile's axis, so the pieces' own
        // lengths, added up, are distances on it.
        var reached = range.lowerBound
        return profile.stretches(covering: range).map { line in
            let distances = line.adjacentPairs().reductions(reached) { traveled, leg in
                traveled + RouteGeometry.distanceMeters(from: leg.0, to: leg.1)
            }
            reached = distances.last ?? reached
            return zip(line, distances).map { coordinate, distance in
                Vertex(coordinate: coordinate, elevation: heights.elevation(at: distance))
            }
        }
    }

    /// `run` as points from `start`, walked evenly in `seconds`, with points
    /// added along any leg too long for one.
    static func points(
        along run: Run,
        from start: Date,
        taking seconds: TimeInterval,
        opensRun: Bool
    ) -> [RecordingPoint] {
        guard let first = run.vertices.first else { return [] }
        let meters = run.meters
        var carried = [point(first, at: start, opensRun: opensRun)]
        var time = start
        for (from, to) in run.vertices.adjacentPairs() {
            let leg = RouteGeometry.distanceMeters(from: from.coordinate, to: to.coordinate)
            guard leg > 0, meters > 0 else { continue }
            let legSeconds = seconds * leg / meters
            let steps = max(1, Int(max(leg / maximumLegMeters, legSeconds / maximumLegSeconds).rounded(.up)))
            for step in 1...steps {
                let fraction = Double(step) / Double(steps)
                carried.append(
                    point(between: from, and: to, at: fraction, on: time.addingTimeInterval(legSeconds * fraction))
                )
            }
            time += legSeconds
        }
        return carried
    }

    static func point(between from: Vertex, and to: Vertex, at fraction: Double, on date: Date) -> RecordingPoint {
        guard fraction < 1 else { return point(to, at: date, opensRun: false) }
        let elevation: Double? = if let low = from.elevation, let high = to.elevation {
            low + (high - low) * fraction
        } else {
            nil
        }
        return point(
            Vertex(
                coordinate: RouteGeometry.interpolate(from: from.coordinate, to: to.coordinate, fraction: fraction),
                elevation: elevation
            ),
            at: date,
            opensRun: false
        )
    }

    static func point(_ vertex: Vertex, at date: Date, opensRun: Bool) -> RecordingPoint {
        RecordingPoint(
            latitude: vertex.coordinate.latitude,
            longitude: vertex.coordinate.longitude,
            timestamp: date,
            horizontalAccuracy: carriedAccuracyMeters,
            elevation: vertex.elevation,
            flags: opensRun ? [.carried, .resumed] : .carried
        )
    }
}
