//
//  PreferenceObservation.swift
//  OpenHikes
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The two observations a controller keeps when it is switched on and off by a
/// preference it does not own.
///
/// The app's half is a `UserDefaults` key, which the defaults notification
/// sees. The system's half can only be asked again, on coming back to the
/// foreground, by `UIApplication`'s message rather than `scenePhase`, which
/// would be on SwiftUI's render path.
///
/// **The two must not be collapsed into one.** A ``LifecycleObservation`` runs
/// its handler on the main actor. `UserDefaults.didChangeNotification` arrives
/// on whichever thread wrote the key, so it needs its `onMainActor`.
@MainActor
final class PreferenceObservation {
    /// Held for as long as the owner is, because releasing a
    /// ``LifecycleObservation`` ends it.
    private var lifecycleObservers: [LifecycleObservation] = []

    /// The untyped one, held for the same reason.
    private var defaultsObservers: [NotificationObservation] = []

    /// - Parameters:
    ///   - lifecycleCenter: Where the foreground message is listened for. A
    ///     suite passes a private one, so it posts nothing process-wide into a
    ///     running test host.
    ///   - defaults: The suite whose changes matter. The process-wide
    ///     notification would fire for every key any part of the app writes.
    ///   - onForeground: Run when the app comes back, to re-ask the system
    ///     switch that cannot be observed.
    ///   - onDefaultsChange: Run when the suite changes, already on the main
    ///     actor.
    func observe(
        lifecycleCenter: NotificationCenter,
        defaults: UserDefaults,
        onForeground: @escaping @MainActor @Sendable () -> Void,
        onDefaultsChange: @escaping @MainActor @Sendable () -> Void
    ) {
        #if canImport(UIKit)
        lifecycleObservers.append(
            LifecycleObservation(.didBecomeActive, on: lifecycleCenter) {
                onForeground()
            }
        )
        #endif
        observe(defaults: defaults, onChange: onDefaultsChange)
    }

    /// The defaults half alone, for an owner with no system switch to re-ask.
    ///
    /// - Parameters:
    ///   - defaults: The suite whose changes matter.
    ///   - onChange: Run when the suite changes, already on the main actor. A
    ///     write made on the main thread is delivered before it returns.
    func observe(
        defaults: UserDefaults,
        onChange: @escaping @MainActor @Sendable () -> Void
    ) {
        defaultsObservers.append(
            NotificationObservation(UserDefaults.didChangeNotification, from: defaults) { _ in
                onMainActor { onChange() }
            }
        )
    }
}
