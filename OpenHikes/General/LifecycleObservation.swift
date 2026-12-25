//
//  LifecycleObservation.swift
//  OpenHikes
//
//  One observation of the app's lifecycle, on every release the app supports.
//  Two things hold on each: the handler runs in the post, synchronously and on
//  the main actor, which `MapCoordinatorLifecycleTests` pins, and releasing
//  the observation ends it.
//
//  On iOS 26 and later both come from the typed messages. Below 26 this is
//  built on ``NotificationObservation``, which runs on the posting thread:
//  UIKit posts these on the main thread, where ``onMainActor(_:)`` runs
//  synchronously. `LifecycleObservationTests` holds both forms to one
//  contract.
//
//  Registered with no subject, so that an untyped post carrying no object
//  reaches it, which is how a suite drives a lifecycle gate.
//

#if canImport(UIKit)
import UIKit

final class LifecycleObservation {
    enum Moment: CaseIterable {
        case didBecomeActive
        case didEnterBackground
        case willEnterForeground
        case didReceiveMemoryWarning
    }

    // periphery:ignore - held and never read: releasing it is what ends the
    // observation.
    /// The typed message's token, or the ``NotificationObservation`` below iOS
    /// 26.
    private let token: Any

    init(
        _ moment: Moment,
        on center: NotificationCenter,
        perform: @escaping @MainActor @Sendable () -> Void
    ) {
        if #available(iOS 26.0, *) {
            token = Self.typedToken(for: moment, on: center, perform: perform)
        } else {
            token = Self.earlierToken(for: moment, on: center, perform: perform)
        }
    }

    /// The form used below iOS 26, on any release, for a suite to hold to the
    /// same contract.
    init(
        earlier moment: Moment,
        on center: NotificationCenter,
        perform: @escaping @MainActor @Sendable () -> Void
    ) {
        token = Self.earlierToken(for: moment, on: center, perform: perform)
    }

    private static func earlierToken(
        for moment: Moment,
        on center: NotificationCenter,
        perform: @escaping @MainActor @Sendable () -> Void
    ) -> NotificationObservation {
        NotificationObservation(moment.name, on: center) { _ in onMainActor(perform) }
    }

    @available(iOS 26.0, *)
    private static func typedToken(
        for moment: Moment,
        on center: NotificationCenter,
        perform: @escaping @MainActor @Sendable () -> Void
    ) -> NotificationCenter.ObservationToken {
        switch moment {
        case .didBecomeActive:
            center.addObserver(for: UIApplication.DidBecomeActiveMessage.self) { _ in perform() }
        case .didEnterBackground:
            center.addObserver(for: UIApplication.DidEnterBackgroundMessage.self) { _ in perform() }
        case .willEnterForeground:
            center.addObserver(for: UIApplication.WillEnterForegroundMessage.self) { _ in perform() }
        case .didReceiveMemoryWarning:
            center.addObserver(for: UIApplication.DidReceiveMemoryWarningMessage.self) { _ in perform() }
        }
    }
}

extension LifecycleObservation.Moment {
    /// The untyped name UIKit posts, which the typed messages are bridged
    /// from.
    var name: Notification.Name {
        switch self {
        case .didBecomeActive: UIApplication.didBecomeActiveNotification
        case .didEnterBackground: UIApplication.didEnterBackgroundNotification
        case .willEnterForeground: UIApplication.willEnterForegroundNotification
        case .didReceiveMemoryWarning: UIApplication.didReceiveMemoryWarningNotification
        }
    }

}
#endif
