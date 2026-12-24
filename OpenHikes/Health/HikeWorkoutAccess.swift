//
//  HikeWorkoutAccess.swift
//  OpenHikes
//
//  What a workout written outside a recording needs of the recorder and the
//  app: an edit's replacement, a retry, a walk from the watch.
//

import Foundation
import SwiftData

@MainActor
struct HikeWorkoutAccess {
    let writer: any HikeWorkoutWriting
    /// The recorder's, on which every path into Health takes its turn.
    let queue: HikeWorkoutQueue
    let container: ModelContainer
    let defaults: UserDefaults
    let weatherState: () -> WeatherBadgeState
}

extension HikeWorkoutAccess {
    /// `nil` for a launch with no Health: see
    /// ``OpenHikesModel/makeWorkoutWriter()``.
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
