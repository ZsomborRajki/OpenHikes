//
//  MovementReminderHarness.swift
//  OpenHikesTests
//
//  The fixtures the reminder suites share: a notifier that records what it was
//  told instead of talking to `UserNotifications`, a fixed instant the suites
//  hand to the controller's own `at:` and `on:` parameters, and a controller
//  wired to the first of those. A clock moved by hand also lets a suite cross
//  dusk while a permission prompt is waiting for its answer.
//
//  Its own type rather than static members on one suite, for the reason
//  ``LiveActivityHarness`` is: the suites are split by subject — the policy,
//  the controller, the recorder's half of the wiring, the walk's — and a
//  fixture reachable from only one of them would force that split to follow
//  the fixtures instead.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import Testing
import UIKit

/// Everything the controller says, in the order it said it.
///
/// Most of the protocol's members are `async` and most of these witnesses are
/// not, which is legal and deliberate — a synchronous function witnesses an
/// `async` requirement, and a stub that suspended would be modelling a delay
/// nothing here is about.
///
/// ``authorize()`` is the exception, because for it the delay *is* the
/// subject: the hiker can leave a permission prompt on screen for as long as
/// they like, and what the app does with an answer that arrives after they
/// resumed is the whole of what ``holdsThePrompt`` exists to test. ``post(_:)``
/// is the other: a severe-weather pass marks its alerts said before it posts,
/// and what a refusal that arrives late may take back is what
/// ``holdsThePost`` exists to test.
@MainActor
final class StubMovementReminderNotifier: MovementReminderNotifying {
    /// What the hiker said to the permission prompt. Settable because
    /// "reminders are on but permission was refused" is a real state and the
    /// controller has to keep quiet in it.
    var isAuthorized = true
    /// Leaves the next prompt on screen until ``answerPrompt(allowing:)``,
    /// modelling the hiker who reads it slowly. One prompt only: a second
    /// one is answered from ``isAuthorized`` as usual, which is what lets a
    /// test hold *the first* answer and still pause again behind it.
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

    /// Answers a prompt ``holdsThePrompt`` left on screen. The answer belongs
    /// to that prompt alone, so a later one is unaffected by it.
    func answerPrompt(allowing allowed: Bool) {
        let continuation = pendingPrompt
        pendingPrompt = nil
        continuation?.resume(returning: allowed)
    }

    /// Waits until the held prompt is actually on screen.
    ///
    /// The controller *schedules* the ask rather than running it, so a test
    /// that answered straight after `recordingDidPause` would be answering a
    /// prompt that had not been put up yet — and ``answerPrompt(allowing:)``
    /// drops an answer no continuation is waiting for, so the `settle()` that
    /// follows would then wait for the hiker's reply for as long as the suite
    /// is willing to run.
    ///
    /// Waits for the effect rather than for a number of scheduler turns, for
    /// the reason ``settleDelegateHop(until:sourceLocation:condition:)``
    /// exists: a yield hands the executor to whichever job is next, not to the
    /// notifier's, so a fixed count of them buys an amount of progress that
    /// depends entirely on how loaded the machine is.
    ///
    /// - Returns: whether the prompt arrived. A `false` has already been
    ///   recorded as a failure by the settle; the caller's remaining job is to
    ///   leave rather than answer a prompt that is not there.
    func awaitPrompt(sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        await settleDelegateHop(
            until: "the held permission prompt to be put up",
            sourceLocation: sourceLocation
        ) { self.pendingPrompt != nil }
        return pendingPrompt != nil
    }

    /// The same answer with no prompt, counted separately so a suite can tell
    /// a foreground re-check apart from a question put to the hiker.
    func canPost() -> Bool {
        silentChecks += 1
        return isAuthorized
    }

    /// Refuses the next this many posts, as a centre that throws from `add`
    /// does. A refused post is not in ``posted``: nothing reached the screen.
    var refusesPosts = 0
    private(set) var refusedPosts = 0
    /// Keeps the next post out until ``answerPost(taken:)``, as a centre
    /// slow to answer `add` does, so a test can change what is true while
    /// a banner is on its way. One post only, as ``holdsThePrompt`` is one
    /// prompt: the next is answered at once, which is what lets a test say
    /// something newer behind the held one.
    var holdsThePost = false
    private var pendingPost: CheckedContinuation<Bool, Never>?

    /// Suspends only for a held post, so every other caller is answered in
    /// the turn it asked, as a synchronous witness answered it.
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

    /// Answers the post ``holdsThePost`` kept out: `true` as a centre that
    /// took the request, `false` as one whose `add` threw.
    func answerPost(taken: Bool) {
        let continuation = pendingPost
        pendingPost = nil
        continuation?.resume(returning: taken)
    }

    /// Waits until the held post is out, for the reason ``awaitPrompt(sourceLocation:)``
    /// waits for the prompt.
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
    /// A fixed instant so nothing here reads the wall clock. The value is
    /// arbitrary; that it never moves is the point.
    nonisolated static let start = Date(timeIntervalSince1970: fixedEpoch)
    nonisolated private static let fixedEpoch: TimeInterval = 1_750_000_000

    /// The pause anchor every recording assertion is measured from, and a
    /// point due north of it by a given number of metres.
    nonisolated static let anchor = CLLocationCoordinate2D(
        latitude: anchorLatitude,
        longitude: anchorLongitude
    )
    nonisolated private static let anchorLatitude = 47.63
    nonisolated private static let anchorLongitude = 12.86
    /// Somewhere in the Alps, so the fixtures read as a walk rather than as
    /// coordinates at sea level off the coast of Africa.
    nonisolated private static let anchorElevation = 600.0

    /// One degree of latitude on the sphere the app measures distances on, so
    /// a banner about a fix gives the distance the fix was asked for. A
    /// rounder figure puts it a metre or two short, which is another figure in
    /// miles.
    nonisolated private static let metersPerDegreeLatitude = earthRadiusMeters * .pi / 180
    nonisolated private static let earthRadiusMeters = 6_371_008.8

    /// A fix `meters` north of ``anchor``, accurate enough to be measured.
    ///
    /// `takenAt` is the fix's own timestamp, which is not the moment it is
    /// handed over: a cached significant-change event and a batched delivery
    /// both arrive long after they were taken, and the controller is required
    /// to tell the two apart.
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
        /// The controller's own defaults suite, so a test can flip the
        /// hiker's switch the way `HikingSettings`' `@AppStorage` does.
        let defaults: UserDefaults
        /// The name of that suite, for a second `UserDefaults` over it: a
        /// write through one is a switch the controller's observer, scoped to
        /// ``defaults``, has not been told about.
        let suiteName: String
        /// The controller's own notification centre, so a test can drive the
        /// app-becoming-active registration itself. `.default` would work and
        /// is what the app uses, but posting it here would reach every other
        /// controller alive in the test host — and the host is a running app.
        let lifecycleCenter: NotificationCenter
        let clock: TestClock

        /// Posts the app-lifecycle notification the controller's typed
        /// observer is built on.
        ///
        /// The *legacy* name rather than
        /// `lifecycleCenter.post(UIApplication.DidBecomeActiveMessage())`,
        /// deliberately: UIKit itself still posts the untyped notification,
        /// so bridging into a `MainActorMessage` observer is the thing that
        /// has to keep working, and a typed post would test the one path the
        /// app never takes.
        func postDidBecomeActive() {
            lifecycleCenter.post(
                name: UIApplication.didBecomeActiveNotification,
                object: nil
            )
        }
    }

    /// A defaults suite of its own, never the developer's: the controller
    /// reads its switch on every decision, so a test writing to `.standard`
    /// would change the host app's behaviour for every suite after it.
    static func harness(remindersEnabled: Bool = true, clock: TestClock? = nil) -> Harness {
        let notifier = StubMovementReminderNotifier()
        let suiteName = "movement-reminders-\(UUID().uuidString)"
        let suite = UserDefaults(suiteName: suiteName) ?? .standard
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
            suiteName: suiteName,
            lifecycleCenter: center,
            clock: reminderClock
        )
    }
}
