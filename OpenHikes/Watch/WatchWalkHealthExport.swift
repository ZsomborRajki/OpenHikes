//
//  WatchWalkHealthExport.swift
//  OpenHikes
//
//  A walk from the watch, written to Health by the phone, because the watch
//  discards its own workout (`WatchRecorder`).
//
//  Only on the arrival that saved it: `.imported`, never `.alreadyImported`, or
//  a redelivery would write a second workout. A refused import writes nothing,
//  because Health must never hold a walk this app does not. A write Health
//  could not take is not made again by an arrival; the walk is owed from the
//  save that keeps it: see *Owed until it lands* in `HikeWorkoutExport.swift`.
//
//  The distance and the line are the saved hike's, handed on by the import
//  (``ImportedWatchWalk``). The climb and descent are the watch's, off its own
//  accumulator. The pauses are the saved line's (``HikeWorkoutPauses``).
//

import Foundation
import OpenHikesData
import OpenHikesShared

@MainActor
struct WatchWalkHealthExport {
    let health: HikeWorkoutAccess

    /// Whether the hiker asked for walks in Health, read at each arrival.
    var isAsked: Bool { HikeWorkoutExport.isEnabled(in: health.defaults) }

    /// Writes the walk to Health if this arrival saved it and the hiker asked
    /// for that. A write Health could not take stays owed.
    func export(_ walk: WatchRecordedWalk, after outcome: WatchWalkImportOutcome) async {
        guard case .imported(let saved) = outcome, isAsked else { return }
        let request = request(for: walk, savedAs: saved)
        await health.queue.enqueue(for: saved.hikeID) { [health] in
            await HikeWorkoutExport.export(
                request,
                owing: saved.owedWorkoutFiling,
                with: health.writer,
                filingInto: health.container
            )
        }.value
    }

    private func request(for walk: WatchRecordedWalk, savedAs saved: ImportedWatchWalk) -> HikeWorkoutRequest {
        let endedAt = HikeWorkoutPauses.end(
            stoppedAt: walk.endedAt,
            startedAt: walk.startedAt,
            route: saved.route
        )
        return HikeWorkoutRequest(
            hikeID: saved.hikeID,
            startedAt: walk.startedAt,
            endedAt: endedAt,
            pauses: HikeWorkoutPauses.pauses(in: saved.route, from: walk.startedAt, to: endedAt),
            distanceMeters: saved.distanceMeters,
            elevationGainMeters: walk.elevationGainMeters,
            elevationLossMeters: walk.elevationLossMeters,
            weather: HikeWorkoutWeather(
                state: health.weatherState(),
                walkFrom: walk.startedAt,
                to: endedAt
            ),
            route: saved.route
        )
    }
}
