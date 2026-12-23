//
//  WatchWorkoutCollection.swift
//  OpenHikesShared
//
//  What the watch's workout session collects: heart rate, and nothing else.
//
//  What is collected stays in Health, though `WatchRecorder` discards the
//  builder. `HKWorkoutBuilder.h` says of `discardWorkout()` that "Samples that
//  were added to the workout will not be deleted", and Apple's *Running workout
//  sessions* that Apple Watch "saves samples to the HealthKit store" while a
//  session runs. A data source left to HealthKit's defaults can collect energy
//  and distance too: energy the app never says it writes, and a second distance
//  beside the walk the phone writes.
//
//  So the data source keeps heart rate exactly as HealthKit set it up, its
//  predicate included, because the screen's figure has no other feed, and stops
//  the rest. Nothing is turned on that the defaults lack. Nobody has looked in
//  Health after a recording on a real watch, but what is never collected cannot
//  be left behind.
//
//  The decision is made over HealthKit's own identifier strings, which keeps
//  HealthKit out of this package; the suite holds them to its constants.
//

import Foundation

/// Which of the types a live workout data source would collect it goes on
/// collecting, and which it is told to stop.
public struct WatchWorkoutCollection: Equatable, Sendable {
    /// `HKQuantityTypeIdentifier.heartRate`'s raw value.
    static let heartRate = "HKQuantityTypeIdentifierHeartRate"

    /// Every type the watch reads off the session's builder. A figure that
    /// starts reading another adds it here, or it is never collected.
    static let read: Set<String> = [heartRate]

    public let kept: Set<String>
    public let stopped: Set<String>

    /// - Parameter defaults: the identifiers of the data source's
    ///   `typesToCollect`, as HealthKit filled them in.
    public init(defaults: Set<String>) {
        kept = defaults.intersection(Self.read)
        stopped = defaults.subtracting(Self.read)
    }
}
