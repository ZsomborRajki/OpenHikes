//
//  HikeDetailPreparation.swift
//  OpenHikes
//
//  The work behind the hike's screen that grows with its route: one walk of the
//  line, off the main actor, for the profile and every figure.
//

import Foundation
import OpenHikesData

nonisolated struct HikeDetailPreparedContent: Sendable {
    let profile: RouteProfile
    let figures: HikeDetailFigures
    /// The segments the line's pauses cut it into, or none for a hike in one
    /// piece — see ``RouteSegments``.
    let segments: [RouteSegment]
    /// The line both were built from, so that nothing after this reads it from
    /// the hike again: see ``ShownLine``.
    let line: SelectedLine.Line
    /// ``TrailWalkRecord/routeRevision(of:)``, worked out here so that a
    /// matched fix never hashes the line on the main actor.
    let walkRevision: String

    /// What a walk started from the hike's bar needs of the line.
    var walkableLine: WalkableLine { WalkableLine(profile: profile, revision: walkRevision) }
}

/// A line as ``TrailWalkSession/start(hike:profile:revision:)`` takes it: the
/// profile and the revision of one line, so that neither can be had without
/// the other.
nonisolated struct WalkableLine: Sendable {
    let profile: RouteProfile
    /// See ``HikeDetailPreparedContent/walkRevision``.
    let revision: String
}

nonisolated enum HikeDetailPreparation {
    /// `@concurrent` rather than a detached task, so a view torn down cancels
    /// it with its `.task(id:)`.
    ///
    /// One walk of the route: the profile hands each leg it measures to the
    /// statistics builder. A cancelled walk throws before
    /// ``HikeRouteStatistics/Builder/finish()``, so no figure is ever built
    /// from part of a route.
    @concurrent
    static func prepare(_ line: SelectedLine.Line) async throws(CancellationError) -> HikeDetailPreparedContent {
        assertOffMainThread(
            "Hike detail route preparation must stay off the main thread"
        )
        var statistics = HikeRouteStatistics.Builder(distanceMeters: line.distanceMeters)
        var segments = RouteSegments.Builder()
        let profile = try RouteProfile.cancellable(route: line.route) { point, segmentMeters in
            statistics.consume(point, segmentMeters: segmentMeters)
            segments.consume(point, segmentMeters: segmentMeters)
        }
        let walkRevision = TrailWalkRecord.routeRevision(of: line.route)
        guard !Task.isCancelled else { throw CancellationError() }
        let figures = makeFigures(
            distanceMeters: line.distanceMeters,
            statistics: statistics.finish(),
            // The rule a recording is named by, so a walk saved as a loop is a
            // loop on its screen.
            shape: RouteShape.of(route: line.route),
            hasGraph: ElevationChartView.draws(profile)
        )
        return HikeDetailPreparedContent(
            profile: profile,
            figures: figures,
            segments: segments.finish(distanceMeters: line.distanceMeters),
            line: line,
            walkRevision: walkRevision
        )
    }

    /// The same, for the line `read` holds, waited for here rather than on
    /// the main actor. A read that failed is built as a line with no points.
    @concurrent
    static func prepare(reading read: SelectedLine.Read) async throws(CancellationError) -> HikeDetailPreparedContent {
        try await prepare(await read.line ?? .nothing)
    }

    /// The same, for a line handed in as its points and its length — a
    /// shared hike's preview, which has its own.
    @concurrent
    static func prepare(
        route: [RouteCoordinate],
        distanceMeters: Double
    ) async throws(CancellationError) -> HikeDetailPreparedContent {
        try await prepare(SelectedLine.Line(route: route, distanceMeters: distanceMeters))
    }

    private static func makeFigures(
        distanceMeters: Double,
        statistics: HikeRouteStatistics,
        shape: RouteShape?,
        hasGraph: Bool
    ) -> HikeDetailFigures {
        HikeDetailFigures(
            // The place card's strip, in the recording screen's order.
            distance: Stat("Distance", lengthMeters: distanceMeters),
            time: statistics.duration.map { duration in
                Stat("Duration", HikeFormat.duration(duration), spokenValue: HikeFormat.spokenDuration(duration))
            } ?? estimatedTime(distanceMeters: distanceMeters, statistics: statistics),
            gain: statistics.elevation.gainMeters.map { meters in
                Stat("Elevation Gain", heightMeters: meters)
            },
            loss: statistics.elevation.lossMeters.map { meters in
                Stat("Elevation Loss", heightMeters: meters)
            },
            highest: statistics.elevation.highMeters.map { meters in
                Stat("Max Elevation", heightMeters: meters)
            },
            lowest: statistics.elevation.lowMeters.map { meters in
                Stat("Min Elevation", heightMeters: meters)
            },
            // Two clocks over one distance, each named for its own.
            overallSpeed: statistics.averageMetersPerSecond.map { metersPerSecond in
                Stat("Overall Avg Speed", metersPerSecond: metersPerSecond, spokenAs: "Overall Average Speed")
            },
            movingSpeed: statistics.movingAverageMetersPerSecond.map { metersPerSecond in
                Stat("Moving Avg Speed", metersPerSecond: metersPerSecond, spokenAs: "Moving Average Speed")
            },
            maxSpeed: statistics.maxMetersPerSecond.map { metersPerSecond in
                Stat("Max Speed", metersPerSecond: metersPerSecond)
            },
            trackPoints: Stat("Track Points", statistics.pointCount.formatted()),
            // A part of *Distance*, which already includes it, so written as a
            // distance and not by the elevation formatter.
            inferredPath: statistics.inferredMeters.map { meters in
                Stat("Inferred Path", lengthMeters: meters)
            },
            start: statistics.startDate.map { date in
                Stat("Start", formatted(date))
            },
            end: statistics.endDate.map { date in
                Stat("End", formatted(date))
            },
            walked: walked(from: statistics.startDate, to: statistics.endDate),
            shape: shape,
            hasGraph: hasGraph
        )
    }

    /// The line's first and last clocked moments, or `nil` for a line with no
    /// clock. In the clock's order: an imported track can run its clock
    /// against its points.
    private static func walked(from start: Date?, to end: Date?) -> ClosedRange<Date>? {
        guard let start, let end else { return nil }
        return min(start, end)...max(start, end)
    }

    /// How long a route takes to walk, in place of a clock's duration: see
    /// ``WalkingTimeEstimate``. Labelled as an estimate, and only for a route
    /// with no clock.
    ///
    /// Only with heights, too: without them the rule counts the flat alone,
    /// which on an alpine route is out by a factor of two.
    private static func estimatedTime(
        distanceMeters: Double,
        statistics: HikeRouteStatistics
    ) -> Stat? {
        guard distanceMeters > 0,
              let ascentMeters = statistics.elevation.gainMeters,
              let descentMeters = statistics.elevation.lossMeters else { return nil }
        let seconds = WalkingTimeEstimate.seconds(
            distanceMeters: distanceMeters,
            ascentMeters: ascentMeters,
            descentMeters: descentMeters
        )
        return Stat(
            "Estimated Time",
            HikeFormat.travelTime(seconds),
            spokenValue: HikeFormat.spokenTravelTime(seconds)
        )
    }

    private static func formatted(_ date: Date) -> String {
        date.formatted(
            date: .abbreviated,
            time: .shortened
        )
    }
}

/// A figure drawn short and spoken in words.
nonisolated private extension Stat {
    init(_ label: LocalizedStringResource, lengthMeters meters: Double) {
        self.init(label, HikeFormat.length(meters), spokenValue: HikeFormat.spokenLength(meters))
    }

    init(_ label: LocalizedStringResource, heightMeters meters: Double) {
        self.init(label, HikeFormat.elevation(meters), spokenValue: HikeFormat.spokenElevation(meters))
    }

    init(
        _ label: LocalizedStringResource,
        metersPerSecond: Double,
        spokenAs spokenLabel: LocalizedStringResource? = nil
    ) {
        self.init(
            label,
            HikeFormat.speed(metersPerSecond),
            spokenAs: spokenLabel,
            spokenValue: HikeFormat.spokenSpeed(metersPerSecond)
        )
    }
}
