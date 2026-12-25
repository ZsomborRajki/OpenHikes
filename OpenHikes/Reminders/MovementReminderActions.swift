//
//  MovementReminderActions.swift
//  OpenHikes
//
//  What the button on a reminder does. The system may launch the app only to
//  perform one, with no view behind it, so it goes through
//  ``HikeIntentCoordinator``, as Siri and the Control Center toggle do.
//
//  A tap on the banner itself is left to the system, which opens the app.
//

import Foundation
import os
#if canImport(UserNotifications)
import UserNotifications
#endif

@MainActor
final class MovementReminderActions: NSObject {
    private static let logger = Logger(
        subsystem: "OpenHikes",
        category: "MovementReminders"
    )

    private let recording: HikeIntentCoordinator
    /// Weak, because the model owns both.
    private weak var walkSession: TrailWalkSession?

    init(recording: HikeIntentCoordinator, walkSession: TrailWalkSession?) {
        self.recording = recording
        self.walkSession = walkSession
    }

    /// Becomes the notification centre's delegate. Returns `self` because the
    /// centre holds its delegate weakly: one that nobody keeps is a Resume
    /// button that does nothing.
    @discardableResult func registerAsNotificationDelegate() -> Self {
        #if canImport(UserNotifications)
        UNUserNotificationCenter.current().delegate = self
        #endif
        return self
    }

    /// Performs one button, or nothing when the button is not its kind's, as on
    /// a banner an earlier build delivered.
    func perform(_ action: MovementReminderAction, from kind: MovementReminderKind) async {
        guard action == kind.action else { return }
        switch kind {
        // Never reached, because these have no action. Spelled out so that a
        // new kind fails the build here.
        case .afterDark, .leftTheTrail, .longAutoPause, .severeWeather: break
        case .pauseRecording: await pauseRecording()
        case .resumeRecording: await resumeRecording()
        case .resumeWalk: await resumeWalk()
        }
    }

    /// After the launch's recovery, because no walk is taken up while the
    /// recorder may still find a recording.
    private func resumeWalk() async {
        await recording.settleRecorder()
        walkSession?.resume()
    }

    private func resumeRecording() async {
        do {
            _ = try await recording.resumeRecording()
        } catch {
            // Nobody is listening, and the recording screen shows what is true,
            // a `.preciseLocationRequired` refusal included. A
            // ``HikeIntentFailure`` names no place.
            // swiftlint:disable:next public_error_text
            Self.logger.error("Reminder could not resume the recording: \(error, privacy: .public)")
        }
    }

    private func pauseRecording() async {
        do {
            _ = try await recording.pauseRecording()
        } catch {
            // swiftlint:disable:next public_error_text
            Self.logger.error("Reminder could not pause the recording: \(error, privacy: .public)")
        }
    }
}

#if canImport(UserNotifications)
extension MovementReminderActions: UNUserNotificationCenterDelegate {
    /// The strings are read here, because `UNNotificationResponse` is not
    /// `Sendable`.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let categoryIdentifier = response.notification.request.content.categoryIdentifier
        let actionIdentifier = response.actionIdentifier
        guard let kind = MovementReminderKind.allCases.first(where: { candidate in
            candidate.categoryIdentifier == categoryIdentifier
        }),
            let action = MovementReminderAction(rawValue: actionIdentifier) else { return }
        await perform(action, from: kind)
    }

    // `async` with nothing to await, because it witnesses an `@objc`
    // requirement whose Swift spelling is async.
    // swiftlint:disable async_without_await
    /// Shown with the app in front as well: a hiker looking at the map can have
    /// walked on without noticing that the recording is paused.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
    // swiftlint:enable async_without_await
}
#endif
