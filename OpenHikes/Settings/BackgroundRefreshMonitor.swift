//
//  BackgroundRefreshMonitor.swift
//  OpenHikes
//
//  Whether Background App Refresh is there for the app, kept current for
//  ``BackgroundTrackingSection``: nothing tells a body that reads
//  `UIApplication.shared.backgroundRefreshStatus` that it changed, and a hiker
//  back from turning it on in the Settings app would still see the warning.
//

import Foundation
import Observation
import UIKit

@Observable
final class BackgroundRefreshMonitor {
    private(set) var status: UIBackgroundRefreshStatus

    @ObservationIgnored private let read: () -> UIBackgroundRefreshStatus
    // periphery:ignore - held and never read: releasing it is what ends the
    // observation.
    @ObservationIgnored private var observation: NotificationObservation?

    init(
        read: @escaping () -> UIBackgroundRefreshStatus = { UIApplication.shared.backgroundRefreshStatus },
        notificationCenter: NotificationCenter = .default
    ) {
        self.read = read
        status = read()
        observation = NotificationObservation(
            UIApplication.backgroundRefreshStatusDidChangeNotification,
            on: notificationCenter
        ) { [weak self] _ in
            // UIKit posts it on the main thread, so this runs at once; a post
            // from anywhere else hops.
            onMainActor { [weak self] in
                self?.refresh()
            }
        }
    }

    func refresh() {
        status = read()
    }
}
