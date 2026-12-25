//
//  SystemMovementReminderNotifierTests.swift
//  OpenHikesTests
//
//  Which of iOS's answers lets a reminder out. A pause counts a posted
//  reminder as heard, so an answer that lets through a banner iOS will never
//  show spends the reminder on nobody.
//
//  The real notifier over a centre the suite controls, because the test host's
//  own cannot be made to fail a request.
//

import Foundation
@testable import OpenHikes
import Testing
import UserNotifications

@MainActor
@Suite("The system notifier's permission answers")
struct SystemMovementReminderNotifierTests {
    /// A notification centre whose request for permission always fails.
    final class StubCenter: ReminderNotificationCenter {
        struct RequestFailed: Error {}

        var status = UNAuthorizationStatus.notDetermined
        /// As the real centre's can after permission was given.
        var failsNextAdd = false
        private(set) var authorizationRequests = 0
        private(set) var categoryRegistrations = 0
        private(set) var added: [String] = []

        func authorizationStatus() -> UNAuthorizationStatus { status }

        /// Leaves the question undecided, as a request that throws does at the
        /// real centre.
        func requestAuthorization(options: UNAuthorizationOptions) throws -> Bool {
            authorizationRequests += 1
            throw RequestFailed()
        }

        func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
            categoryRegistrations += 1
        }

        func add(_ request: UNNotificationRequest) throws {
            guard !failsNextAdd else {
                failsNextAdd = false
                throw RequestFailed()
            }
            added.append(request.identifier)
        }

        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
            // Nothing here asks what was taken down.
        }

        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
            // Nothing here asks what was taken down.
        }
    }

    nonisolated static let decided: [UNAuthorizationStatus] = [.denied, .authorized, .provisional, .ephemeral]

    @Test("a failed request leaves nothing a reminder could be posted on")
    func aFailedRequestCannotPost() async {
        let center = StubCenter()
        let notifier = SystemMovementReminderNotifier(center: center)

        #expect(await notifier.authorize() == false)
        #expect(center.status == .notDetermined, "precondition: the question is still open")
        #expect(await notifier.canPost() == false, "iOS shows nothing for a question nobody answered")
    }

    @Test("the silent check agrees with the prompt once the hiker has answered", arguments: decided)
    func theSilentCheckAgreesWithThePrompt(_ status: UNAuthorizationStatus) async {
        let center = StubCenter()
        center.status = status
        let notifier = SystemMovementReminderNotifier(center: center)

        let silent = await notifier.canPost()
        let asked = await notifier.authorize()

        #expect(silent == asked)
        #expect(center.authorizationRequests == 0, "an answered question is not asked again")
    }

    /// Every return to the foreground runs this, so it may neither prompt nor
    /// spend a cross-process call it has no use for.
    @Test(
        "the silent check asks nobody and registers nothing",
        arguments: [UNAuthorizationStatus.notDetermined] + decided
    )
    func theSilentCheckIsSilent(_ status: UNAuthorizationStatus) async {
        let center = StubCenter()
        center.status = status
        let notifier = SystemMovementReminderNotifier(center: center)

        _ = await notifier.canPost()

        #expect(center.authorizationRequests == 0)
        #expect(center.categoryRegistrations == 0)
    }

    /// The answer a caller that marked something said before posting reads
    /// to take it back (`WeatherManager`'s alert watch).
    @Test("a post reports whether the centre took the request")
    func postReportsWhetherTheRequestWasTaken() async {
        let center = StubCenter()
        center.status = .authorized
        let notifier = SystemMovementReminderNotifier(center: center)
        let reminder = MovementReminder(kind: .severeWeather, title: "Weather warning", body: "Storm")

        center.failsNextAdd = true
        #expect(await notifier.post(reminder) == false)
        #expect(await notifier.post(reminder) == true)
        #expect(center.added == [MovementReminderKind.severeWeather.notificationIdentifier])
    }

    /// A walk keeps its pause through a refusal, so a reminder can be held
    /// back for it while the question is still open.
    @Test("a reminder held back behind a failed request is not spent")
    func aHeldBackReminderIsNotSpent() async {
        let center = StubCenter()
        let suite = Scratch.defaults()
        suite.set(true, forKey: SettingsSwitch.movementReminders.key)
        let controller = MovementReminderController(
            notifier: SystemMovementReminderNotifier(center: center),
            defaults: suite,
            lifecycleCenter: NotificationCenter(),
            clock: TestClock(MovementReminderHarness.start).read
        )
        let start = MovementReminderHarness.start

        controller.walkDidPause(trailTitle: "Ridge Loop", atDistance: 0, on: start)
        controller.walkObserved(
            distanceAlongRoute: MovementReminderPolicy.awayMeters + 100,
            at: start.addingTimeInterval(60)
        )
        await controller.settle()
        #expect(
            center.authorizationRequests == 2,
            "precondition: the pause and its reminder both asked, and both requests failed"
        )

        controller.reconcileWithAuthorization(prompting: false)
        await controller.settle()
        #expect(center.added.isEmpty, "a post iOS would not show")

        center.status = .authorized
        controller.reconcileWithAuthorization(prompting: false)
        await controller.settle()
        #expect(
            center.added == [MovementReminderKind.resumeWalk.notificationIdentifier],
            "the reminder was still owed"
        )
    }
}
