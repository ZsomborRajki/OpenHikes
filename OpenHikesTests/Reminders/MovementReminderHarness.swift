//
//  MovementReminderHarness.swift
//  OpenHikesTests
//
//  The fixtures the reminder suites share: a notifier that records what it was
//  told, fixed instants and fixes, and a controller wired to them.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing
import UIKit

/// Everything the controller says, in the order it said it. ``authorize()``
/// and ``post(_:)`` can be held, because either answer can come long after
/// what asked for it is over.
@MainActor
final class StubMovementReminderNotifier: MovementReminderNotifying {
    /// What the hiker said to the permission prompt.
    var isAuthorized = true
    /// Leaves the next prompt on screen until ``answerPrompt(allowing:)``. One
    /// prompt only: a later one is answered from ``isAuthorized``, so a test
    /// can pause again behind the held one.
    var holdsThePrompt = false
    private var pendingPrompt: CheckedContinuation<Bool, Never>?
    private(set) var authorizationRequests = 0
    private(set) var silentChecks = 0
    private(set) var posted: [MovementReminder] = []
    private(set) var withdrawn: [MovementReminderKind] = []

    var postedKinds: [MovementReminderKind] { posted.map(\.kind) }

    func authorize() async -> Bool {
        authorizationRequests += 1
        guard holdsThePrompt else { return isAuthorized }
        holdsThePrompt = false
        return await withCheckedContinuation { pendingPrompt = $0 }
    }

    /// Answers the held prompt, and no later one.
    func answerPrompt(allowing allowed: Bool) {
        let continuation = pendingPrompt
        pendingPrompt = nil
        continuation?.resume(returning: allowed)
    }

    /// Waits until the held prompt is on screen. The controller schedules the
    /// ask, so an answer given at once finds no prompt and is dropped, and the
    /// `settle()` after it waits for good.
    ///
    /// - Returns: whether the prompt arrived. A `false` is already recorded as
    ///   a failure, and leaves nothing to answer.
    func awaitPrompt(sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        await settleDelegateHop(
            until: "the held permission prompt to be put up",
            sourceLocation: sourceLocation
        ) { self.pendingPrompt != nil }
        return pendingPrompt != nil
    }

    /// The same answer with no prompt, counted apart from the asks.
    func canPost() -> Bool {
        silentChecks += 1
        return isAuthorized
    }

    /// Refuses the next this many posts, as a centre that throws from `add`
    /// does. A refused post is not in ``posted``.
    var refusesPosts = 0
    private(set) var refusedPosts = 0
    /// Keeps the next post out until ``answerPost(taken:)``, as a centre slow
    /// to answer `add` does. One post only: the next is answered at once.
    var holdsThePost = false
    private var pendingPost: CheckedContinuation<Bool, Never>?

    /// Suspends only for a held post, so every other caller is answered in the
    /// turn it asked.
    func post(_ reminder: MovementReminder) async -> Bool {
        let taken: Bool
        if holdsThePost {
            holdsThePost = false
            taken = await withCheckedContinuation { pendingPost = $0 }
        } else if refusesPosts > 0 {
            refusesPosts -= 1
            taken = false
        } else {
            taken = true
        }
        if taken {
            posted.append(reminder)
        } else {
            refusedPosts += 1
        }
        return taken
    }

    /// Answers the held post, `false` as a centre whose `add` threw.
    func answerPost(taken: Bool) {
        let continuation = pendingPost
        pendingPost = nil
        continuation?.resume(returning: taken)
    }

    /// Waits until the held post is out, as ``awaitPrompt(sourceLocation:)``
    /// does for the prompt.
    func awaitPost(sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        await settleDelegateHop(
            until: "the held post to be sent",
            sourceLocation: sourceLocation
        ) { self.pendingPost != nil }
        return pendingPost != nil
    }

    func withdraw(_ kind: MovementReminderKind) {
        withdrawn.append(kind)
    }
}

@MainActor
enum MovementReminderHarness {
    /// Arbitrary, and fixed, so that nothing here reads the wall clock.
    nonisolated static let start = Date(timeIntervalSince1970: fixedEpoch)
    nonisolated private static let fixedEpoch: TimeInterval = 1_750_000_000

    /// The pause anchor every recording assertion is measured from.
    nonisolated static let anchor = CLLocationCoordinate2D(
        latitude: anchorLatitude,
        longitude: anchorLongitude
    )
    nonisolated private static let anchorLatitude = 47.63
    nonisolated private static let anchorLongitude = 12.86
    nonisolated private static let anchorElevation = 600.0

    /// One degree of latitude on the sphere the app measures distances on. A
    /// rounder figure puts a fix a metre or two short, which is another figure
    /// in miles.
    nonisolated private static let metersPerDegreeLatitude = earthRadiusMeters * .pi / 180
    nonisolated private static let earthRadiusMeters = 6_371_008.8

    /// A fix `meters` north of ``anchor``, accurate enough to be measured.
    ///
    /// `takenAt` is the fix's own time and not its delivery's, which the
    /// controller has to tell apart.
    nonisolated static func fix(
        northOfAnchorBy meters: Double,
        accuracy: CLLocationAccuracy = 20,
        takenAt timestamp: Date = start
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: anchor.latitude + meters / metersPerDegreeLatitude,
                longitude: anchor.longitude
            ),
            altitude: anchorElevation,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 5,
            timestamp: timestamp
        )
    }

    struct Harness {
        let controller: MovementReminderController
        let notifier: StubMovementReminderNotifier
        /// For a test to flip the hiker's switch in.
        let defaults: UserDefaults
        /// Names that suite, for a second `UserDefaults` over it: a write
        /// through one is a change the controller's observer, scoped to
        /// ``defaults``, has not heard of.
        let settingsID: UUID
        /// The controller's own, because a post on `.default` would reach
        /// every controller alive in the test host, which is a running app.
        let lifecycleCenter: NotificationCenter
        let clock: TestClock

        /// The untyped notification, because that is the one UIKit posts: see
        /// `LifecycleObservationTokenTests`.
        func postDidBecomeActive() {
            lifecycleCenter.post(
                name: UIApplication.didBecomeActiveNotification,
                object: nil
            )
        }
    }

    /// A defaults suite of its own: a write to `.standard` would change the
    /// host app for every suite after it.
    static func harness(remindersEnabled: Bool = true, clock: TestClock? = nil) -> Harness {
        let notifier = StubMovementReminderNotifier()
        let settingsID = UUID()
        let suite = Scratch.defaults(settingsID)
        suite.set(remindersEnabled, forKey: SettingsSwitch.movementReminders.key)
        let center = NotificationCenter()
        let reminderClock = clock ?? TestClock(start)
        return Harness(
            controller: MovementReminderController(
                notifier: notifier,
                defaults: suite,
                lifecycleCenter: center,
                clock: reminderClock.read
            ),
            notifier: notifier,
            defaults: suite,
            settingsID: settingsID,
            lifecycleCenter: center,
            clock: reminderClock
        )
    }
}
