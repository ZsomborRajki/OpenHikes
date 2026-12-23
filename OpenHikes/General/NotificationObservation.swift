//
//  NotificationObservation.swift
//  OpenHikes
//

import Foundation

/// A block-based observer, removed when this is released.
///
/// The center keeps `perform` until then, so a `perform` that holds this
/// object's owner strongly keeps both for good.
nonisolated final class NotificationObservation {
    private let center: NotificationCenter
    private let token: any NSObjectProtocol

    /// - Parameter perform: Runs in the post, on whichever thread posts.
    init(
        _ name: Notification.Name,
        from object: Any? = nil,
        on center: NotificationCenter = .default,
        perform: @escaping @Sendable (Notification) -> Void
    ) {
        self.center = center
        token = center.addObserver(forName: name, object: object, queue: nil, using: perform)
    }

    deinit { center.removeObserver(token) }
}
