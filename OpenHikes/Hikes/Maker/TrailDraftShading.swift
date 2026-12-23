//
//  TrailDraftShading.swift
//  OpenHikes
//
//  The trail being drawn, colored stretch by stretch on the ``RouteShade``
//  scale, from the measurements a saved hike's line has. Hiking only: the
//  other modes run along roads, where neither a SAC grade nor a hill matters.
//
//  Both ways are measured, not just the one *Color By* is on: moving it has
//  to repaint the line straight away, and neither answer asks anything of the
//  network.
//
//  - **Difficulty** comes from the trail graph, only from the cache, once no
//    leg is still waiting.
//  - **Elevation** comes from the heights ``TrailDraftElevation`` reads,
//    interpolated between its two hundred readings. A leg drawn dashed is
//    left uncolored: its straight line is not ground anyone will walk, and
//    colors would hide the dashes that say so.
//
//  ``offered`` stays set while the line changes. Each edit throws the colors
//  away until the line is measured again, and a section shown only with them
//  would hide and come back with every point.
//

import CoreLocation
import Foundation
import Observation
import OpenHikesData

/// The colors of the trail being drawn, and what asks for them. Not part of the
/// drawing: closing the maker forgets them.
@Observable
final class TrailDraftShading {
    /// Non-isolated, so that releasing the last reference never requires the
    /// main actor.
    nonisolated deinit { /* intentionally empty */ }

    /// Bumped on every change to what the map should draw. The map observes
    /// this alone and reads ``stretches(for:)`` in the same pass.
    private(set) var revision = 0

    /// The ways of coloring this drawing that have had an answer since the
    /// maker opened. The *Color By* section is shown while this is not empty.
    private(set) var offered: Set<RouteColoring> = []

    /// The line's stretches in each coloring that has some, in route order.
    @ObservationIgnored private var stretches: [RouteColoring: [RouteShading.Stretch]] = [:]

    /// The measurement in flight, if any. Readable so that a suite can wait on
    /// it.
    @ObservationIgnored private(set) var measurement: Task<Void, Never>?

    @ObservationIgnored private let draft: TrailDraft
    @ObservationIgnored private let provider: (any TrailGraphProviding)?
    /// Identifies the line the measurements are about, so that a late answer is
    /// dropped and not drawn over the next one.
    @ObservationIgnored private var generation = 0

    /// - Parameter provider: the graph the hiking legs are routed over, or
    ///   `nil`, and then nothing is graded.
    init(draft: TrailDraft, provider: (any TrailGraphProviding)?) {
        self.draft = draft
        self.provider = provider
    }

    /// The stretches to draw for `coloring`: none at all for *None*.
    func stretches(for coloring: RouteColoring) -> [RouteShading.Stretch] {
        stretches[coloring] ?? []
    }

    /// The line moved. The grades are asked for again at once if no leg is
    /// still being routed; otherwise the leg that lands last asks. The heights
    /// come back through ``heightsDidLand(_:)``.
    func drawingDidChange() {
        forget()
        measureDifficulty()
    }

    /// The line's heights have been read: color it by steepness.
    func heightsDidLand(_ samples: RouteHeightSamples) {
        guard draft.travelMode == .hiking else { return }
        let route = draft.routeCoordinates
        guard samples.describes(route) else { return }
        let measured = Self.withoutDegradedLegs(samples.interpolating(route), legs: draft.legs)
        start(.elevation) {
            await RouteSteepness.measuredRuns(route: measured).map { run in
                RouteShading.Stretch(shade: run.shade, coordinates: run.coordinates, meters: run.meters)
            }
        }
    }

    /// Forgets everything, the offer included.
    func clear() {
        forget()
        offered = []
    }

    /// `route` with no height on any point of a leg that is drawn dashed, so
    /// that ``RouteSteepness`` ends a stretch where one begins. Its two ends go
    /// too, or a window spanning it would be the grade of the placeholder.
    ///
    /// `legs` are the ones `route` was flattened from, so leg *n* starts where
    /// leg *n − 1* ends (``TrailLeg/flattened(_:)``).
    private static func withoutDegradedLegs(_ route: [RouteCoordinate], legs: [TrailLeg]) -> [RouteCoordinate] {
        var cleared = route
        var start = 0
        for leg in legs {
            let end = min(start + leg.coordinates.count - 1, route.count - 1)
            guard start <= end else { break }
            if leg.snap.isDegraded {
                for index in start...end { cleared[index].elevation = nil }
            }
            start = end
        }
        return cleared
    }

    private func measureDifficulty() {
        guard draft.travelMode == .hiking, let provider, !draft.isRouting else { return }
        let route = draft.routeCoordinates
        guard route.count > 1 else { return }
        start(.difficulty) {
            let runs = await HikeTrailAnalysis.difficultyRuns(route: route, provider: provider, downloading: false)
            return runs.compactMap { run in
                run.category.shade.map { shade in
                    RouteShading.Stretch(shade: shade, coordinates: run.coordinates, meters: run.meters)
                }
            }
        }
    }

    /// Runs `measure` and publishes its answer as the line's `coloring`, unless
    /// the line has moved on. Chained onto the measurement already running,
    /// because the grades and the heights are two questions about one line and
    /// one must not cancel the other.
    private func start(
        _ coloring: RouteColoring,
        _ measure: @escaping @Sendable () async -> [RouteShading.Stretch]
    ) {
        let started = generation
        let previous = measurement
        measurement = Task { [weak self] in
            await previous?.value
            let answered = await measure()
            guard let self, !Task.isCancelled, started == generation else { return }
            publish(answered, as: coloring)
        }
    }

    private func publish(_ measured: [RouteShading.Stretch], as coloring: RouteColoring) {
        // No entry for an empty answer, so that ``forget()`` wakes the map only
        // when there were colors to take off it.
        stretches[coloring] = measured.isEmpty ? nil : measured
        if !measured.isEmpty { offer(coloring) }
        revision &+= 1
    }

    /// Only when it is new, so that an answer landing does not wake the section
    /// for nothing.
    private func offer(_ coloring: RouteColoring) {
        guard !offered.contains(coloring) else { return }
        offered.insert(coloring)
    }

    /// Drops both answers and cancels whatever was going to replace them.
    private func forget() {
        generation &+= 1
        measurement?.cancel()
        measurement = nil
        guard !stretches.isEmpty else { return }
        stretches = [:]
        revision &+= 1
    }
}
