//
//  RecordingPreparation.swift
//  OpenHikes
//

import CoreLocation
import Foundation
import OpenHikesData
import OpenHikesShared

nonisolated struct PreparedRecording: Sendable {
    let route: [RouteCoordinate]
    /// The unmatched trace, kept once matching makes `route` differ from it.
    let rawRoute: [RouteCoordinate]
    let distanceMeters: Double
    /// The saved line's own length: the plain sum along `route`, with none of
    /// the stationary windows ``distanceMeters`` retracts — and, like it and
    /// like every sum along a stored route, none of the legs a pause opened
    /// (see ``RouteBoundary``).
    ///
    /// Not a second opinion about how far the hiker went — `distanceMeters`
    /// is that, and is the figure the hike shows. This is the *axis* a walk's
    /// coverage is measured on, which is `RouteProfile.totalDistanceMeters`
    /// and nothing else: `TrailWalkSession` starts every followed walk
    /// against that number, and the summary draws its covered stretches on
    /// that axis once the route revision agrees. So the recording's own
    /// walk — see ``HikeWalk/recorded(_:prepared:)`` — has to use the same
    /// scale, or its stretches would end before or beyond the saved line.
    ///
    /// Summed here, where the points are already being walked off the main
    /// thread, rather than by building a `RouteProfile` at save time: that is
    /// twenty thousand points of trigonometry on the main actor, at the one
    /// moment a hiker is waiting for their hike to appear.
    let routeLengthMeters: Double
    /// How long the recording was actually recording: the sum of the gaps
    /// between consecutive saved points, with the leg a pause opened left
    /// out — ``RecordingDistanceAccumulator/recordedDuration``, the same
    /// figure the live average speed is divided by.
    ///
    /// The evidence is the points rather than the clock, because the clock
    /// counts time nothing was recorded. `TrackJournalMetadata.pausedIntervals`
    /// is not the whole record of when a recording was not running:
    /// `HikeRecorder.finishRecovery` parks a session recovered at launch in
    /// `.paused` / `.needsDecision` without writing a pause, and no interval
    /// exists at all for the stretch between the process being killed and the
    /// relaunch that found the journal. A walk measured on wall-clock minus
    /// those intervals reported a walk of one minute, recovered an hour later,
    /// as an hour and eleven minutes of walking.
    ///
    /// A gap the hiker *did* walk still counts: a lost signal is an ordinary
    /// gap between two consecutive points and is summed like any other. Only a
    /// pause boundary — see ``RouteBoundary`` — takes its leg out.
    let recordedSeconds: TimeInterval
    let startedAt: Date
    let matchedTrailName: String?
    let matchResult: TrailMatchResult?
    /// What the line was put together from, where trail matching left a
    /// stretch the hiker can still answer for — see ``RouteAssembly``. Set
    /// by ``RecordingPreparation/forSave(points:startedAt:graph:gapDistances:)``.
    var assembly: RouteAssembly?
    /// The ends of the line that were not walked, for the saved hike to say
    /// so — see ``RouteEdit/NotOnFoot``.
    var notOnFoot: RouteEdit.NotOnFoot?
    /// What kind of line the saved route is — see ``RouteShape`` — for a
    /// name made at the save. Read here, off the main thread with the rest of
    /// the walk, rather than in ``HikeRecorder/persist(_:prepared:customName:)``.
    let shape: RouteShape?
}

nonisolated enum RecordingPreparation {
    /// Whether a recording's points, once normalized, make a line it can be
    /// saved with: whether a leg of them was walked —
    /// ``TrailRuns/hasWalkedLeg(arrivingAcrossPause:)``.
    ///
    /// One point is a place, not a line, and so are two with a pause between
    /// them: a paused leg is neither distance nor trail (``RouteBoundary``),
    /// so the hike would be saved with 0 m and no map would draw it. Two
    /// points used to be enough, which saved a fix, a pause and a fix as just
    /// that (#1973). Stop asks the same before it offers a name, of the live
    /// figures and then of the journal — see ``RecordingStopStep``.
    static func hasWalkedLeg(_ points: some Sequence<RecordingPoint>) -> Bool {
        TrailRuns.hasWalkedLeg(arrivingAcrossPause: points.lazy.map { $0.flags.contains(.resumed) })
    }

    /// Turns journalled fixes into the values a `Hike` is built from.
    static func prepare(
        points: [RecordingPoint],
        startedAt: Date,
        graph: TrailGraph? = nil,
        gapDistances: [Int: Double] = [:],
        routeChoices: [Int: TrailRouteChoice] = [:]
    ) throws(RecordingFailure) -> PreparedRecording {
        let deduplicated = normalizedPoints(points)
        guard hasWalkedLeg(deduplicated) else { throw .tooShort }

        let match = graph.map { trailGraph in
            TrailMatcher.match(
                points: deduplicated,
                graph: trailGraph,
                gapDistances: gapDistances
            )
        }
        return preparedRecording(
            points: deduplicated,
            startedAt: startedAt,
            match: match,
            routeChoices: routeChoices
        )
    }

    /// Everything a Stop saves, without occupying the main actor: the line
    /// with each stretch trail matching touched at its default, the pieces
    /// that line was put together from, and whether its ends were walked.
    ///
    /// The defaults are ``RouteReviewSection/defaultChoice``: an ambiguous
    /// stretch keeps the measurement, a confident one the trail, a gap the
    /// mapped route where there is one. That is the line a hiker who changed
    /// nothing used to save from the review this replaces, and
    /// ``PreparedRecording/assembly`` is what lets them change it afterwards.
    ///
    /// `@concurrent` rather than a detached task: the matching and distance
    /// work stays in the caller's task, so the caller's priority carries
    /// through, and — because the typed `throws(RecordingFailure)` survives —
    /// the failure propagates as itself. A detached task erases it to
    /// `any Error`, which forced the caller to re-catch and re-wrap a value
    /// it had already typed.
    @concurrent
    static func forSave(
        points: [RecordingPoint],
        startedAt: Date,
        graph: TrailGraph?,
        gapDistances: [Int: Double]
    ) async throws(RecordingFailure) -> PreparedRecording {
        assertOffMainThread("Recording preparation must stay off the main thread")
        var prepared = try prepare(points: points, startedAt: startedAt, graph: graph, gapDistances: gapDistances)
        if graph != nil, let match = prepared.matchResult {
            let sections = RouteReviewSection.sections(in: match)
            if !sections.isEmpty {
                prepared = try prepareResolved(
                    points: points,
                    startedAt: startedAt,
                    matchResult: match,
                    choices: RouteReviewSection.defaultLegChoices(of: sections)
                )
                prepared.assembly = assembly(of: match, sections: sections, rebuilding: prepared)
            }
        }
        let distances = RouteTrim.distances(along: prepared.route)
        prepared.notOnFoot = RouteEdit.NotOnFoot(RouteCarriedEnds.found(in: prepared.route, distances: distances))
        return prepared
    }

    /// The pieces of `prepared`'s line, kept only if they put that very line
    /// together again: a hike whose pieces describe some other line would
    /// have its answers changed on ground they are not about.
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

    static func prepareResolved(
        points: [RecordingPoint],
        startedAt: Date,
        matchResult: TrailMatchResult,
        choices: [Int: TrailRouteChoice]
    ) throws(RecordingFailure) -> PreparedRecording {
        let deduplicated = normalizedPoints(points)
        guard hasWalkedLeg(deduplicated) else { throw .tooShort }
        return preparedRecording(
            points: deduplicated,
            startedAt: startedAt,
            match: matchResult,
            routeChoices: choices
        )
    }

    private static func preparedRecording(
        points deduplicated: [RecordingPoint],
        startedAt: Date,
        match: TrailMatchResult?,
        routeChoices: [Int: TrailRouteChoice]
    ) -> PreparedRecording {
        let rawRoute = deduplicated.map(\.routeCoordinate)
        let preparedPoints: [RecordingPoint]
        if let match, !routeChoices.isEmpty {
            preparedPoints = match.points(resolving: routeChoices)
        } else {
            preparedPoints = match?.points ?? deduplicated
        }
        let usesMatchedRoute = RouteReviewSection.pointsMoved(
            preparedPoints,
            from: deduplicated
        )

        // One distance rule, whether or not matching moved the line: the same
        // accumulator the hiker watched tick during the recording, replayed
        // over whatever geometry is being saved. A plain sum over the matched
        // legs is not the same rule — it hands back the stationary windows the
        // live readout retracted — so the hike came out longer than the walk
        // the hiker watched, with nothing to say which figure to believe.
        var accumulator = RecordingDistanceAccumulator()
        // The geometric length rides along in the same pass, by the same
        // arithmetic `RouteProfile` uses on the saved row — see
        // ``PreparedRecording/routeLengthMeters``.
        var routeLength = 0.0
        var previousCoordinate: CLLocationCoordinate2D?
        for point in preparedPoints {
            accumulator.append(point)
            // `.resumed` is what the saved route carries as a pause boundary,
            // and a paused leg is no distance on the profile either.
            if let previousCoordinate, !point.flags.contains(.resumed) {
                routeLength += RouteGeometry.distanceMeters(
                    from: previousCoordinate,
                    to: point.coordinate
                )
            }
            previousCoordinate = point.coordinate
        }
        let route = preparedPoints.map(\.routeCoordinate)
        return PreparedRecording(
            route: route,
            // No match means `route` already is the raw trace; a second copy
            // would double the row without preserving any additional fact.
            rawRoute: usesMatchedRoute ? rawRoute : [],
            distanceMeters: accumulator.distanceMeters,
            routeLengthMeters: routeLength,
            recordedSeconds: accumulator.recordedDuration,
            startedAt: startedAt,
            matchedTrailName: usesMatchedRoute
                ? match?.matchedTrailName
                : nil,
            matchResult: match,
            shape: RouteShape.of(route: route)
        )
    }

    /// Normalizes without occupying the main actor.
    ///
    /// `@concurrent` rather than a detached task: the sort and dedup stay in
    /// the caller's task, so abandoning a recovery or a resync cancels them
    /// and the caller's priority carries through instead of being pinned here.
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
    /// moment, and dropped in its favour by ``normalizedPoints(_:)``: the
    /// phone's is the better fix of the two. Either side, ends included.
    /// ``TrackJournal/mergeWidgetFixes(_:)`` keeps no fix this near another.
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
