//
//  BackgroundRefreshMonitorTests.swift
//  OpenHikesTests
//
//  A hiker who turns Background App Refresh on in the Settings app and comes
//  back should see the warning go. That rests on the monitor hearing UIKit's
//  notification and reading the status again; what each status says is
//  ``BackgroundTrackingWarningsTests``'.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing
import UIKit

@Suite("Background App Refresh monitor")
@MainActor
struct BackgroundRefreshMonitorTests {
    @Test("the status is read again when UIKit says it changed")
    func followsTheNotification() {
        let reading = Mutex(UIBackgroundRefreshStatus.denied)
        let center = NotificationCenter()
        let monitor = BackgroundRefreshMonitor(
            read: { reading.withLock { $0 } },
            notificationCenter: center
        )
        #expect(monitor.status == .denied)

        reading.withLock { $0 = .available }
        // Posted on the main thread, as UIKit posts it, so the monitor reads
        // the status before `post` returns.
        center.post(name: UIApplication.backgroundRefreshStatusDidChangeNotification, object: nil)

        #expect(monitor.status == .available)
    }

    @Test("nothing is read again until the notification comes")
    func waitsForTheNotification() {
        let reading = Mutex(UIBackgroundRefreshStatus.denied)
        let center = NotificationCenter()
        let monitor = BackgroundRefreshMonitor(
            read: { reading.withLock { $0 } },
            notificationCenter: center
        )

        reading.withLock { $0 = .restricted }
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        #expect(monitor.status == .denied)

        center.post(name: UIApplication.backgroundRefreshStatusDidChangeNotification, object: nil)
        #expect(monitor.status == .restricted)
    }
}
