//
//  WatchMainActorDelivery.swift
//  OpenHikesWatch
//
//  The bridge a `nonisolated` framework callback uses to reach main-actor state
//  without allocating a task for every delivery.
//
//  A copy of `OpenHikes/General/MainActorDelivery.swift`, which argues the
//  shape. The watch target cannot import the app, and in the shared package
//  this would be a cross-module call per GPS fix, not reliably inlined.
//  `CLLocationManager` and `HKLiveWorkoutBuilder` are created on the main actor
//  here, so both deliver to the main thread and take the synchronous path.
//

import Foundation

@inline(__always)
nonisolated func onMainActor(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { body() }
    } else {
        Task { @MainActor in body() }
    }
}
