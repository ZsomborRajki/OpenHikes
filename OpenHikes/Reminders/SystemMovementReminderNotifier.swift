//
//  SystemMovementReminderNotifier.swift
//  OpenHikes
//
//  The `UserNotifications` half of the reminders. It decides nothing.
//
//  The categories have to be registered before a notification that carries one
//  is posted, or it is delivered with no buttons. So ``authorize()`` registers
//  them, and every path that posts has run it first.
//

import Foundation
import os
#if canImport(UserNotifications)
import UserNotifications
#endif

@MainActor
final class SystemMovementReminderNotifier: MovementReminderNotifying {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "MovementReminders"
    )

    /// Registering again is harmless, but it is a cross-process call, and this
    /// runs at every pause.
    private var hasRegisteredCategories = false

    #if canImport(UserNotifications)
    private let center: any ReminderNotificationCenter

    init(center: any ReminderNotificationCenter = UNUserNotificationCenter.current()) {
        self.center = center
    }
    #endif

    func authorize() async -> Bool {
        #if canImport(UserNotifications)
        registerCategoriesIfNeeded()
        let status = await center.authorizationStatus()
        guard status == .notDetermined else { return Self.delivers(status) }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.error(
                "Notification authorization failed: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
        #else
        return false
        #endif
    }

    /// Registers no categories, because this runs on every return to the
    /// foreground, and nothing is posted before ``authorize()`` has run.
    func canPost() async -> Bool {
        #if canImport(UserNotifications)
        return Self.delivers(await center.authorizationStatus())
        #else
        return false
        #endif
    }

    @discardableResult func post(_ reminder: MovementReminder) async -> Bool {
        #if canImport(UserNotifications)
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.categoryIdentifier = reminder.categoryIdentifier
        content.sound = .default
        content.interruptionLevel = reminder.kind.interruptionLevel
        content.relevanceScore = reminder.kind.relevanceScore
        let request = UNNotificationRequest(
            identifier: reminder.notificationIdentifier,
            content: content,
            trigger: Self.trigger(after: reminder.delay)
        )
        do {
            try await center.add(request)
            return true
        } catch {
            let kind = reminder.kind.rawValue
            Self.logger.error(
                "Could not post \(kind, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
        #else
        return false
        #endif
    }

    func withdraw(_ kind: MovementReminderKind) {
        #if canImport(UserNotifications)
        let identifiers = [kind.notificationIdentifier]
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        #endif
    }

    #if canImport(UserNotifications)
    /// `nil` for a reminder about what the hiker is doing right now, which a
    /// trigger could deliver after they have answered it. A time interval only
    /// for one posted ahead of its moment (``MovementReminder/delay``), which
    /// an overdue delay is not.
    static func trigger(after delay: TimeInterval?) -> UNTimeIntervalNotificationTrigger? {
        guard let delay, delay > 0 else { return nil }
        return UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
    }

    /// One function for both questions, so that the silent one cannot allow
    /// what the one that asks would not.
    private static func delivers(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .ephemeral, .provisional: true
        case .denied, .notDetermined: false
        @unknown default: false
        }
    }

    private func registerCategoriesIfNeeded() {
        guard !hasRegisteredCategories else { return }
        hasRegisteredCategories = true
        let categories = MovementReminderKind.allCases.map { kind in
            UNNotificationCategory(
                identifier: kind.categoryIdentifier,
                // A kind with no button registers a category with no actions.
                actions: kind.action.map { action in
                    [
                        UNNotificationAction(
                            identifier: action.rawValue,
                            title: action.title,
                            // No `.foreground`, so that the system runs the
                            // action without bringing the app to the front.
                            options: []
                        ),
                    ]
                } ?? [],
                intentIdentifiers: [],
                options: []
            )
        }
        center.setNotificationCategories(Set(categories))
    }
    #endif
}
