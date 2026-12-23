//
//  RecordingPreparation.swift
//  OpenHikes
//

import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct PreparedRecording: Sendable {
    let route: [RouteCoordinate]
    /// The unmatched trace, kept once matching makes `route` differ from it.
    let rawRoute: [RouteCoordinate]
    let distanceMeters: Double
    /// The saved line's own length: the plain sum along `route`, without the
    /// stationary windows ``distanceMeters`` retracts and, like it, without
    /// the legs a pause opened (``RouteBoundary``).
    ///
    /// It is the axis a walk's coverage is measured on,
    /// `RouteProfile.totalDistanceMeters`, and never the distance the hike
    /// shows. ``HikeWalk/recorded(_:prepared:)`` has to use it, or the walk's
    /// stretches would end short of the saved line or past it. Measured here,
    /// off the main thread, while the hiker waits for the save.
    let routeLengthMeters: Double
    /// How long the recording was recording: the gaps between consecutive
    /// saved points, without the leg a pause opened.
    /// ``RecordingDistanceAccumulator/recordedDuration``, which the live
    /// average speed is divided by.
    ///
    /// Never the wall clock minus `TrackJournalMetadata.pausedIntervals`,
    /// which is incomplete: a session recovered at launch is parked without a
    /// pause being written, and the time between the process being killed and
    /// the relaunch is in no interval. A gap the hiker walked with no signal
    /// still counts.
    let recordedSeconds: TimeInterval
    let startedAt: Date
    let matchedTrailName: String?
    let matchResult: TrailMatchResult?
    /// What the line was put together from, where trail matching left a
    /// stretch the hiker can still answer for: see ``RouteAssembly``.
    var assembly: RouteAssembly?
    /// The ends of the line that were not walked: see ``RouteEdit/NotOnFoot``.
    var notOnFoot: RouteEdit.NotOnFoot?
    /// What kind of line the saved route is, for a name made at the save. Read
    /// here, off the main thread.
    let shape: RouteShape?
}

nonisolated enum RecordingPreparation {
    /// Whether a recording's points, once normalized, make a line it can be
    /// saved with: whether a leg of them was walked
    /// (``TrailRuns/hasWalkedLeg(arrivingAcrossPause:)``).
    ///
    /// Never a count of points: two with a pause between them are no line,
    /// because a paused leg is neither distance nor trail (``RouteBoundary``),
    /// and the hike would be saved with 0 m and drawn on no map. Stop asks the
    /// same before it offers a name.
    static func hasWalkedLeg(_ points: some Sequence<RecordingPoint>) -> Bool {
        TrailRuns.hasWalkedLeg(arrivingAcrossPause: points.lazy.map { $0.flags.contains(.resumed) })
    }

    /// Everything a Stop saves: the line with each stretch trail matching
    /// touched at its ``RouteReviewSection/defaultChoice``, the pieces it was
    /// put together from, which let the hiker change those answers later, and
    /// whether its ends were walked.
    ///
    /// - Parameter points: the recording's fixes, already through
    ///   ``normalizedPoints(_:)``. `gapDistances` names them by index, so
    ///   normalizing here could leave it describing other legs.
    static func prepare(
        points: [RecordingPoint],
        startedAt: Date,
        graph: TrailGraph? = nil,
        gapDistances: [Int: Double] = [:]
    ) throws(RecordingFailure) -> PreparedRecording {
        guard hasWalkedLeg(points) else { throw .tooShort }

        let match = graph.map { trailGraph in
            TrailMatcher.match(points: points, graph: trailGraph, gapDistances: gapDistances)
        }
        let sections = match.map(RouteReviewSection.sections(in:)) ?? []
        var prepared = preparedRecording(
            points: points,
            startedAt: startedAt,
            match: match,
            routeChoices: RouteReviewSection.defaultLegChoices(of: sections)
        )
        if let match, !sections.isEmpty {
            prepared.assembly = assembly(of: match, sections: sections, rebuilding: prepared)
        }
        return prepared
    }

    /// ``prepare(points:startedAt:graph:gapDistances:)`` off the main actor.
    @concurrent
    static func forSave(
        points: [RecordingPoint],
        startedAt: Date,
        graph: TrailGraph?,
        gapDistances: [Int: Double]
    ) async throws(RecordingFailure) -> PreparedRecording {
        assertOffMainThread("Recording preparation must stay off the main thread")
        return try prepare(points: points, startedAt: startedAt, graph: graph, gapDistances: gapDistances)
    }

    /// The pieces of `prepared`'s line, kept only if they put that very line
    /// together again: otherwise an answer would change ground it is not
    /// about.
    private static func assembly(
        of match: TrailMatchResult,
        sections: [RouteReviewSection],
        rebuilding prepared: PreparedRecording
    ) -> RouteAssembly? {
        guard let assembly = RouteAssembly.saved(from: match, sections: sections),
              assembly.line(saved: prepared.route, raw: prepared.rawRoute).route == prepared.route
        else { return nil }
        return assembly
    }

    private static func preparedRecording(
        points: [RecordingPoint],
        startedAt: Date,
        match: TrailMatchResult?,
        routeChoices: [Int: TrailRouteChoice]
    ) -> PreparedRecording {
        let preparedPoints: [RecordingPoint]
        if let match, !routeChoices.isEmpty {
            preparedPoints = match.points(resolving: routeChoices)
        } else {
            preparedPoints = match?.points ?? points
        }
        let usesMatchedRoute = RouteReviewSection.pointsMoved(
            preparedPoints,
            from: points
        )

        // Whether or not matching moved the line, the accumulator the hiker
        // watched is replayed over what is saved. A plain sum over the legs
        // hands back the stationary windows it retracted, and the hike would
        // come out longer than the walk.
        var accumulator = RecordingDistanceAccumulator()
        for point in preparedPoints { accumulator.append(point) }
        let route = preparedPoints.map(\.routeCoordinate)
        let distances = RouteTrim.distances(along: route)
        return PreparedRecording(
            route: route,
            // No match means `route` already is the raw trace.
            rawRoute: usesMatchedRoute ? points.map(\.routeCoordinate) : [],
            distanceMeters: accumulator.distanceMeters,
            routeLengthMeters: distances.last ?? 0,
            recordedSeconds: accumulator.recordedDuration,
            startedAt: startedAt,
            matchedTrailName: usesMatchedRoute
                ? match?.matchedTrailName
                : nil,
            matchResult: match,
            notOnFoot: RouteEdit.NotOnFoot(RouteCarriedEnds.found(in: route, distances: distances)),
            shape: RouteShape.of(route: route)
        )
    }

    /// ``normalizedPoints(_:)`` off the main actor.
    @concurrent
    static func normalizedPointsOffMain(
        _ points: [RecordingPoint]
    ) async -> [RecordingPoint] {
        assertOffMainThread(
            "Recording normalization must stay off the main thread"
        )
        return normalizedPoints(points)
    }

    /// How near a fix of the phone's a widget fix is taken for the same
    /// moment, and dropped in its favour by ``normalizedPoints(_:)``. Either
    /// side, ends included. ``TrackJournal/mergeWidgetFixes(_:)`` keeps no fix
    /// this near another.
    static let widgetDuplicateSeconds: TimeInterval = 5

    static func normalizedPoints(
        _ points: [RecordingPoint]
    ) -> [RecordingPoint] {
        let ordered = points.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
            let firstIsWidget = lhs.flags.contains(.widgetSourced)
            let secondIsWidget = rhs.flags.contains(.widgetSourced)
            if firstIsWidget != secondIsWidget { return !firstIsWidget }
            return lhs.horizontalAccuracy < rhs.horizontalAccuracy
        }
        let foregroundTimestamps = TimestampIndex(
            ordered.compactMap { point in
                point.flags.contains(.widgetSourced) ? nil : point.timestamp
            }
        )
        var deduplicated: [RecordingPoint] = []
        deduplicated.reserveCapacity(ordered.count)
        for point in ordered {
            if point.flags.contains(.widgetSourced),
               foregroundTimestamps.contains(point.timestamp, within: widgetDuplicateSeconds) {
                continue
            }
            guard point.timestamp != deduplicated.last?.timestamp else { continue }
            deduplicated.append(point)
        }
        return deduplicated
    }
}
