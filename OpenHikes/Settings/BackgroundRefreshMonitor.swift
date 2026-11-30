//
//  BackgroundRefreshMonitor.swift
//  OpenHikes
//
//  Whether Background App Refresh is there for the app, kept current for
//  ``BackgroundTrackingSection``.
//
//  The section used to read `UIApplication.shared.backgroundRefreshStatus`
//  in its body, which nothing told it about. A hiker who read that Background
//  App Refresh was off, turned it on in the Settings app and came back saw the
//  warning still there, until something unrelated drew the section again. So
//  the reading is an observable value here, read again whenever UIKit posts
//  `backgroundRefreshStatusDidChangeNotification`, and the section draws from
//  it. Built as ``PowerStateMonitor`` is, with the reader and the notification
//  center injected, so a suite can move the status without the Settings app.
//

import Foundation
import Observation
import UIKit

@Observable
final class BackgroundRefreshMonitor {
    private(set) var status: UIBackgroundRefreshStatus

    @ObservationIgnored private let read: () -> UIBackgroundRefreshStatus
    @ObservationIgnored nonisolated private let center: NotificationCenter
    /// Unregistered by the `isolated deinit` below, as in
    /// ``PowerStateMonitor``.
    @ObservationIgnored private var token: NSObjectProtocol?

    init(
        read: @escaping () -> UIBackgroundRefreshStatus = { UIApplication.shared.backgroundRefreshStatus },
        notificationCenter: NotificationCenter = .default
    ) {
        self.read = read
        center = notificationCenter
        status = read()
        token = notificationCenter.addObserver(
            forName: UIApplication.backgroundRefreshStatusDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            // UIKit posts it on the main thread, so this runs at once; a post
            // from anywhere else hops.
            onMainActor { [weak self] in
                self?.refresh()
            }
        }
    }

    isolated deinit {
        if let token { center.removeObserver(token) }
    }

    /// Reads the status again, and publishes it only if it moved.
    func refresh() {
        let next = read()
        guard next != status else { return }
        status = next
    }
}
