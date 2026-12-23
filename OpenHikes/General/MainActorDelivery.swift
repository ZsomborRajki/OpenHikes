//
//  MainActorDelivery.swift
//  OpenHikes
//

import Foundation

/// Runs `body` on the main actor, synchronously when the caller is already
/// there: the bridge a `nonisolated` framework callback uses to reach
/// main-actor state.
///
/// A `Task { @MainActor in … }` costs an allocation and a hop for every
/// delivery, and loses the order: two separate tasks have none between them,
/// and ``RecordingFixPolicy`` drops the older fix of a pair that arrives
/// reordered. Core Location delivers on the run loop of the thread its manager
/// was created on, which in this app is the main one, so its fixes take the
/// synchronous path.
///
/// The fallback is for every other caller, because `MainActor.assumeIsolated`
/// answers a wrong guess with a trap.
@inline(__always)
nonisolated func onMainActor(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { body() }
    } else {
        Task { @MainActor in body() }
    }
}
