//
//  WatchRecorder+Delegates.swift
//  OpenHikesWatch
//
//  What Core Location and HealthKit tell the recorder. Apart from
//  `WatchRecorder.swift` for that file's length.
//

import CoreLocation
import Foundation
import HealthKit
import OpenHikesShared
import os

nonisolated extension WatchRecorder: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations fixes: [CLLocation]) {
        // Core Location batches, and a batch out of order meets the
        // accumulator's `interval > 0` guard and loses the older fix silently.
        let sorted = fixes.sorted { $0.timestamp < $1.timestamp }
        onMainActor { [weak self] in
            guard let self else { return }
            for location in sorted {
                if phase == .recording {
                    received(location)
                } else if phase == .paused, autoPause.isPaused {
                    receivedWhileAutoPaused(location)
                } else {
                    receivedWhileIdle(location)
                }
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        onMainActor { [weak self] in self?.authorizationSettled(as: status) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Logged and not shown: Core Location reports a transient
        // `kCLErrorLocationUnknown` under trees and in gullies, and it resolves
        // itself.
        Self.logger.debug("Location failed: \(error.localizedDescription, privacy: .public)")
    }
}

nonisolated extension WatchRecorder: HKWorkoutSessionDelegate {
    func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Self.logger.debug("Workout session moved to state \(toState.rawValue, privacy: .public)")
        // Every other state is read and not obeyed: the hiker's buttons are the
        // authority on whether a recording is running. A stopped session still
        // keeps the app running, and so the fixes coming; an ended one does not,
        // and on the session still held it is an end Stop did not ask for.
        guard toState == .ended else { return }
        onMainActor { [weak self] in self?.interrupt(workoutSession, by: WatchInterruption(failure: nil)) }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Self.logger.error("Workout session failed: \(error.localizedDescription, privacy: .public)")
        // HealthKit reports a failure before the change of state it causes, so
        // the reason is the one that is told.
        let interruption = WatchInterruption(failure: error)
        onMainActor { [weak self] in self?.interrupt(workoutSession, by: interruption) }
    }
}

nonisolated extension WatchRecorder: HKLiveWorkoutBuilderDelegate {
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        // The walk's pauses are the accumulator's, and its distance is measured
        // from the fixes.
    }

    func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        // Heart rate is all the data source collects. A figure that reads
        // another type has it collected too: see ``WatchWorkoutCollection``.
        guard collectedTypes.contains(HKQuantityType(.heartRate)),
              let statistics = workoutBuilder.statistics(for: HKQuantityType(.heartRate))
        else { return }
        let unit = HKUnit.count().unitDivided(by: .minute())
        let beats = statistics.mostRecentQuantity()?.doubleValue(for: unit)
        // The sample's own time, so the screen can tell a reading from the last
        // one before the sensor stopped.
        let sampledAt = statistics.mostRecentQuantityDateInterval()?.end
        onMainActor { [weak self] in
            guard let self, workout.admitsCollection(from: workoutBuilder) else { return }
            stats.update(heartRateBPM: beats, sampledAt: sampledAt)
        }
    }
}
