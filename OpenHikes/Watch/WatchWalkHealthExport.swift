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
import SwiftData

@MainActor
struct WatchWalkHealthExport {
    let writer: any HikeWorkoutWriting
    /// The recorder's, so a walk's write takes its turn with everything else
    /// asked of Health for its hike.
    let queue: HikeWorkoutQueue
    let container: ModelContainer
    let defaults: UserDefaults
    /// The phone's weather, kept only when the reading is about this walk: see
    /// ``HikeWorkoutWeather``.
    let weatherState: () -> WeatherBadgeState

    /// Whether the hiker asked for walks in Health, read at each arrival.
    var isAsked: Bool { HikeWorkoutExport.isEnabled(in: defaults) }

    /// Writes the walk to Health if this arrival saved it and the hiker asked
    /// for that. A write Health could not take stays owed.
    func export(_ walk: WatchRecordedWalk, after outcome: WatchWalkImportOutcome) async {
        guard case .imported(let saved) = outcome, isAsked else { return }
        let request = request(for: walk, savedAs: saved)
        await queue.enqueue(for: saved.hikeID) { [writer, container] in
            await HikeWorkoutExport.export(
                request,
                owing: saved.owedWorkoutFiling,
                with: writer,
                filingInto: container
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
                state: weatherState(),
                walkFrom: walk.startedAt,
                to: endedAt
            ),
            route: saved.route
        )
    }
}

extension WatchWalkHealthExport {
    /// The export through `recorder`'s writer and its queue, or `nil` on a
    /// launch with no Health.
    init?(recorder: HikeRecorder, container: ModelContainer, defaults: UserDefaults) {
        guard let writer = recorder.workoutWriter else { return nil }
        self.init(
            writer: writer,
            queue: recorder.workoutQueue,
            container: container,
            defaults: defaults,
            weatherState: recorder.weatherState
        )
    }
}
