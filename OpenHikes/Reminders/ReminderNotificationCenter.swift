//
//  ReminderNotificationCenter.swift
//  OpenHikes
//
//  The slice of `UNUserNotificationCenter` that
//  ``SystemMovementReminderNotifier`` calls, for a suite to stand in for. The
//  real one in a test host answers what the simulator was told once, and its
//  request for permission cannot be made to fail.
//

import Foundation
#if canImport(UserNotifications)
import UserNotifications

/// The status and not the settings object, because `UNNotificationSettings`
/// cannot be built outside the framework.
@MainActor
protocol ReminderNotificationCenter: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: ReminderNotificationCenter {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await notificationSettings().authorizationStatus
    }
}
#endif
