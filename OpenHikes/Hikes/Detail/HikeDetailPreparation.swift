//
//  HikeDetailPreparation.swift
//  OpenHikes
//
//  The route-sized work behind the hike detail screen: one walk of the route
//  that yields the elevation profile and every stat, off the main actor.
//

import Foundation
import OpenHikesData

nonisolated struct HikeDetailPreparedContent: Sendable {
    let profile: RouteProfile
    /// Every figure, as a list — what a screen that lists them all draws.
    let stats: [Stat]
    /// The same figures by name, for the hike's own screen, which draws each
    /// where it belongs — see ``HikeDetailFigures``.
    let figures: HikeDetailFigures
    /// The segments the line's pauses cut it into, or none for a hike in one
    /// piece — see ``RouteSegments``.
    let segments: [RouteSegment]
    /// The line both were built from, handed on with them, so that nothing
    /// that follows the hiker along it reads the line from the hike again —
    /// see ``ShownLine``.
    let line: SelectedLine.Line
    /// The line as a walk names it — ``TrailWalkRecord/routeRevision(of:)``
    /// — worked out here with the rest, so a matched fix asks whether a walk
    /// is along it without hashing the line on the main actor.
    let walkRevision: String
}

extension HikeDetailView {
    /// The line the detail screen's profile was built from, as its follow
    /// loop hands it on.
    struct PreparedLine {
        /// ``ShownLine/revision`` when the line was read.
        let revision: Int
        let line: SelectedLine.Line
        /// The line as a walk names it — see
        /// ``HikeDetailPreparedContent/walkRevision``.
        let walkRevision: String
    }
}

nonisolated enum HikeDetailPreparation {
    /// `@concurrent` rather than a detached task: this stays part of the
    /// caller's task, so `.task(id:)` tearing down the view cancels the
    /// profile build without a hand-written cancellation handler, and the
    /// route-sized work still runs on the concurrent executor.
    ///
    /// One walk, not two. The profile's cumulative index and the statistics'
    /// max speed both need the distance between consecutive points, and that
    /// trigonometry is what a long route costs; the profile hands each segment
    /// to the statistics builder as it computes it. Cancellation is the
    /// profile's, so a torn-down view never builds statistics from a partial
    /// route — the walk throws before ``HikeRouteStatistics/Builder/finish()``
    /// is reached.
    @concurrent
    static func prepare(_ line: SelectedLine.Line) async throws(CancellationError) -> HikeDetailPreparedContent {
        assertOffMainThread(
            "Hike detail route preparation must stay off the main thread"
        )
        // The single route-sized walk behind every number and the elevation
        // chart.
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
            // Read off the whole line, here with the rest of the route-sized
            // work: the rule a recording is named by, so a walk saved as a
            // loop is a loop on its screen.
            shape: RouteShape.of(route: line.route),
            hasGraph: ElevationChartView.draws(profile)
        )
        return HikeDetailPreparedContent(
            profile: profile,
            stats: figures.all,
            figures: figures,
            segments: segments.finish(distanceMeters: line.distanceMeters),
            line: line,
            walkRevision: walkRevision
        )
    }

    /// The same, for the line `read` holds, waited for here rather than on
    /// the main actor.
    @concurrent
    static func prepare(reading read: SelectedLine.Read) async throws(CancellationError) -> HikeDetailPreparedContent {
        let line = SelectedLine.Line(route: await read.route, distanceMeters: await read.distanceMeters)
        return try await prepare(line)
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
            // The first three are the place card's strip — the same three, in
            // the same order, as the recording screen's.
            distance: Stat(
                "Distance",
                Measurement(value: distanceMeters, unit: UnitLength.meters)
                    .formatted(.measurement(width: .abbreviated, usage: .road)),
                headline: true
            ),
            time: statistics.duration.map { duration in
                Stat("Duration", HikeFormat.duration(duration), headline: true)
            } ?? estimatedTime(distanceMeters: distanceMeters, statistics: statistics),
            gain: statistics.elevation.gainMeters.map { meters in
                Stat("Elevation Gain", HikeFormat.elevation(meters), headline: true)
            },
            loss: statistics.elevation.lossMeters.map { meters in
                Stat("Elevation Loss", HikeFormat.elevation(meters))
            },
            highest: statistics.elevation.highMeters.map { meters in
                Stat("Max Elevation", HikeFormat.elevation(meters))
            },
            lowest: statistics.elevation.lowMeters.map { meters in
                Stat("Min Elevation", HikeFormat.elevation(meters))
            },
            // Two clocks over one distance, named for the clock rather than
            // left as a bare "Avg Speed" that has always been the elapsed one
            // without saying so. Spelled out on both: relabelling only the
            // new one would leave the older still answering a question it
            // was never measuring.
            overallSpeed: statistics.averageMetersPerSecond.map { metersPerSecond in
                Stat("Overall Avg Speed", HikeFormat.speed(metersPerSecond), spokenAs: "Overall Average Speed")
            },
            movingSpeed: statistics.movingAverageMetersPerSecond.map { metersPerSecond in
                Stat("Moving Avg Speed", HikeFormat.speed(metersPerSecond), spokenAs: "Moving Average Speed")
            },
            maxSpeed: statistics.maxMetersPerSecond.map { metersPerSecond in
                Stat("Max Speed", HikeFormat.speed(metersPerSecond))
            },
            trackPoints: Stat("Track Points", statistics.pointCount.formatted()),
            // Named for what it is rather than hidden in the distance: the
            // total already includes it, so the honest thing is to say how
            // much of that total the app worked out rather than saw.
            //
            // A distance, and formatted like *Distance* rather than by the
            // elevation formatter — which is what it used to go through, so a
            // reader looking at "3.1 mi" was told that 412 m of it was
            // inferred.
            inferredPath: statistics.inferredMeters.map { meters in
                Stat(
                    "Inferred Path",
                    Measurement(value: meters, unit: UnitLength.meters)
                        .formatted(.measurement(width: .abbreviated, usage: .road))
                )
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

    /// The line's first and last clocked moments as one stretch of time, or
    /// `nil` for a line with no clock.
    ///
    /// In the clock's order, whichever end of the line it started at: an
    /// imported track can run its clock against its points, and it was walked
    /// between the same two moments. Dropped for being out of order, they
    /// were read nowhere, where the *Start* and *End* rows had said both.
    private static func walked(from start: Date?, to end: Date?) -> ClosedRange<Date>? {
        guard let start, let end else { return nil }
        return min(start, end)...max(start, end)
    }

    /// How long a route with no clock takes to walk, in the slot a clock's
    /// duration would fill — see ``WalkingTimeEstimate``.
    ///
    /// Only where there is no clock: a measured duration always wins, and the
    /// two are never drawn together. Labelled as an estimate, and written the
    /// way the trail maker writes a planned time, so it never passes for a
    /// measurement.
    ///
    /// Only where the route has heights, too. Without them the rule has
    /// nothing to count but the flat, and a flat figure on an alpine route is
    /// out by the factor of two this stat exists to correct — no figure is the
    /// honest answer there, as it is for the climb itself.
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
        return Stat("Estimated Time", HikeFormat.travelTime(seconds), headline: true)
    }

    private static func formatted(_ date: Date) -> String {
        date.formatted(
            date: .abbreviated,
            time: .shortened
        )
    }
}
