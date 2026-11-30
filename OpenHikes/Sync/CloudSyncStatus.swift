//
//  CloudSyncStatus.swift
//  OpenHikes
//
//  What the settings screen is allowed to say about sync, and the only place
//  that decides how to say it.
//
//  Separate from ``CloudSyncCoordinator`` because the two answer different
//  questions. The coordinator owns the container, the switch and the mirroring
//  observer; this owns the sentence. Splitting them is what lets the reducer
//  be driven straight from a test — see ``CloudSyncCoordinator/apply(_:)`` —
//  without a settings screen, and keeps every string the row can show in one
//  file. Each is written with `String(localized:)`: a literal handed back as
//  a bare `String` is drawn verbatim and never reaches the String Catalog
//  (#1028).
//
//  Both are `@MainActor` and `@Observable`, and the coordinator holds this as
//  a plain `let`, so a SwiftUI body reads it directly with nothing to await.
//

import CloudKit
import Foundation
import Observation
import OpenHikesData

/// Whether iCloud is usable at all, in the terms a person would recognise.
///
/// Deliberately not `CKAccountStatus` itself: two of its cases mean "ask again
/// later" and the screen has nothing useful to say about the difference.
nonisolated enum CloudAccountStatus: Equatable, Sendable {
    case available
    case noAccount
    case restricted
    case unknown

    init(_ status: CKAccountStatus) {
        switch status {
        case .available: self = .available
        case .noAccount: self = .noAccount
        case .restricted: self = .restricted
        default: self = .unknown
        }
    }

    var isUsable: Bool { self == .available }
}

/// What sync is doing right now.
nonisolated enum CloudSyncActivity: Equatable, Sendable {
    /// This launch's store was never built to mirror: the switch is off, or
    /// storage fell back to memory.
    ///
    /// Its own case rather than ``paused`` because of what it says about the
    /// account: nothing asked iCloud about one, and nothing is going to. A
    /// launch in this state is settled, so the row answers from here instead
    /// of waiting on a round-trip nobody started.
    case disabled
    /// Something went wrong that isn't going to fix itself by waiting.
    case failed(String)
    case idle
    /// There is no Apple Account this device can sync with.
    case paused
    /// A pass ended on a failure mirroring clears itself — no signal, rate
    /// limiting, or a record zone it is rebuilding from scratch.
    ///
    /// Its own case rather than ``idle`` because the two differ in the only
    /// way that matters here: nothing was transferred. Folding it into
    /// ``idle`` put "Synced with iCloud" and a freshly stamped time on a pass
    /// that never left the device. It is deliberately not ``failed`` either —
    /// the retry is silent and succeeds on its own, so "Sync Problem" would
    /// be a headline nobody can act on and nothing would come along to clear.
    case retrying
    case working
}

@MainActor
@Observable
final class CloudSyncStatus {
    var account: CloudAccountStatus = .unknown
    var activity: CloudSyncActivity = .paused
    var lastSyncedAt: Date?

    /// Whether the user's switch and this launch's store disagree — see
    /// ``CloudSyncCoordinator/pendingRelaunch``.
    ///
    /// Outranks everything else the row could say. A store that is mirroring
    /// while the switch reads off is not "Synced with iCloud", and saying so
    /// would be the one sentence a person in that state would be right to call
    /// a lie.
    ///
    /// This is a state the app is designed to reach, not one it is waiting to
    /// stop reaching, so the strings below are the feature rather than a
    /// stopgap: the relaunch is what applies the switch, and the row is where
    /// a person finds that out.
    var pendingRelaunch = false

    /// The mirroring events that have begun and not yet ended, by the
    /// identifier each begins and ends under (``CloudSyncEvent``).
    ///
    /// A pass is one event's start/end bracket, and nothing promises one ends
    /// before the next begins. With one flag for "under way", the first of
    /// two to end settled the row while the other was still running.
    ///
    /// An event that began and never ended would hold the row on "Syncing…"
    /// until the account changed or the app was next opened, since only
    /// ``paused()`` and ``disabled()`` forget one. That mirroring posts an end
    /// for every event it begins is assumed, not watched (``CloudSyncEvent``).
    private var eventsInFlight: Set<UUID> = []

    /// When the last round ended: `nil` before the first, and once
    /// ``paused()`` or ``disabled()`` has forgotten one.
    ///
    /// What places an end with no beginning on record (``end(_:raising:)``).
    /// It is stamped as the end is heard, a moment after mirroring posted
    /// it, so an event that began in that moment is taken for one that ran
    /// beside the round: the mistake that keeps a failure rather than the
    /// one that loses it.
    private var lastRoundEndedAt: Date?

    /// The worst thing the round under way has raised, or the last round,
    /// once it is over.
    ///
    /// A round is the events that overlap: it opens when one begins with none
    /// in flight, and closes when the last of them ends, which is when the row
    /// settles on what this holds. So the order they end in changes nothing,
    /// and a clean end cannot erase what another event in its round raised a
    /// moment earlier. Without that, every failure raised during an export
    /// was erased by the event after it: "Sync Problem", its detail line and
    /// ``CloudSyncSettings``' warning icon were unreachable.
    ///
    /// Transient problems are held here too, so that a round the network cut
    /// short waits for iCloud rather than saying it synced.
    private var roundProblem: RoundProblem?

    /// The two kinds of thing a round can raise, ranked. A permanent failure
    /// outranks a transient one within the same round: the user can act on
    /// the first and there is nothing to act on in the second.
    private enum RoundProblem {
        case transient
        case permanent(String)
    }

    /// The headline the settings row shows.
    var title: String {
        if pendingRelaunch { return String(localized: "Restart to Apply") }
        // Ahead of the account, which on a launch that does not mirror is
        // still `.unknown` and always will be: nothing asked iCloud about it,
        // and "Checking iCloud…" over a settled row is a wait that never ends.
        if activity == .disabled { return activityTitle }
        switch account {
        case .available: return activityTitle
        case .noAccount: return String(localized: "No Apple Account")
        case .restricted: return String(localized: "iCloud Restricted")
        case .unknown: return String(localized: "Checking iCloud…")
        }
    }

    /// The line underneath it. Always says something concrete: "why isn't this
    /// working" is the only question this section exists to answer.
    var detail: String {
        if pendingRelaunch {
            return String(localized: "Quit and reopen OpenHikes to finish changing this setting.")
        }
        if activity == .disabled { return activityDetail }
        switch account {
        case .available:
            return activityDetail
        case .noAccount:
            return String(localized: "Sign in to iCloud in the Settings app to sync your hikes across your devices.")
        case .restricted:
            return String(localized: "This device’s settings don’t allow iCloud, so hikes stay on this device.")
        case .unknown:
            return String(localized: "Asking iCloud whether it’s available on this device.")
        }
    }

    private var activityTitle: String {
        switch activity {
        case .disabled: String(localized: "Sync Off")
        case .failed: String(localized: "Sync Problem")
        case .idle: String(localized: "Synced with iCloud")
        case .paused: String(localized: "Sync Off")
        case .retrying: String(localized: "Waiting for iCloud")
        case .working: String(localized: "Syncing…")
        }
    }

    private var activityDetail: String {
        switch activity {
        case .disabled:
            String(localized: "Your hikes stay on this device only.")
        case .failed(let reason):
            reason
        case .idle:
            // Without a time to show, only where the hikes are: the
            // section's footer already says what stays on the device.
            lastSyncedAt.map { date in
                String(localized: "Last synced \(HikeFormat.timestamp(date)).")
            } ?? String(localized: "Your hikes are kept in your private iCloud storage.")
        case .paused:
            String(localized: "Your hikes stay on this device only.")
        case .retrying:
            lastSyncedAt.map { date in
                String(localized: """
                    iCloud hasn’t finished this yet. It will catch up on its own. \
                    Last synced \(HikeFormat.timestamp(date)).
                    """)
            } ?? String(localized: "iCloud hasn’t finished this yet. It will catch up on its own.")
        case .working:
            String(localized: "Sending and receiving your hikes and photo details.")
        }
    }

    /// Starts a pass. The first of a round clears what the last round
    /// raised, rather than its end doing so, which is what lets a failure
    /// outlive the round that raised it while still being cleared by the next
    /// attempt.
    func began(_ pass: CloudSyncPass) {
        if eventsInFlight.isEmpty { roundProblem = nil }
        eventsInFlight.insert(pass.id)
        activity = .working
    }

    /// Ends a pass that raised nothing.
    ///
    /// - Parameter stampingSync: whether the pass was an import or an export,
    ///   which stamps the time whether or not it carried any hikes: the time
    ///   says when this device and iCloud last agreed, not when something
    ///   last moved. A setup is neither, so it leaves the time where the last
    ///   import or export put it. The time is this pass's own, so it is
    ///   stamped whatever else its round raised; the row shows it once
    ///   nothing in the round is left to say otherwise.
    func finished(_ pass: CloudSyncPass, stampingSync: Bool = true) {
        if stampingSync { lastSyncedAt = .now }
        end(pass, raising: nil)
    }

    /// Ends a pass on a failure waiting will not fix. It claims no sync time.
    func failed(_ pass: CloudSyncPass, reason: String) {
        end(pass, raising: .permanent(reason))
    }

    /// Ends a pass on a transient failure: nothing was transferred, and
    /// mirroring will try again without being asked.
    func retrying(_ pass: CloudSyncPass) {
        end(pass, raising: .transient)
    }

    /// Ends `pass`, and settles the row if it was the last of its round.
    ///
    /// An end with no beginning on record, from an event already under way
    /// when the observer was attached or one ``paused()`` forgot, is placed
    /// by when it began. With a round in flight, it joins that round. With
    /// none, one that began before the last round ended ran beside that
    /// round and joins it, so its success cannot clear a failure the round
    /// raised. One that began after it, or with no round before it, is a
    /// later attempt whose beginning went unheard, and a round of its own.
    private func end(_ pass: CloudSyncPass, raising problem: RoundProblem?) {
        let wasHeard = eventsInFlight.remove(pass.id) != nil
        if !wasHeard, eventsInFlight.isEmpty, !ranBesideTheLastRound(pass) {
            roundProblem = nil
        }
        switch problem {
        case .permanent: roundProblem = problem
        case .transient: if roundProblem == nil { roundProblem = .transient }
        case nil: break
        }
        guard eventsInFlight.isEmpty else { return }
        lastRoundEndedAt = .now
        switch roundProblem {
        case nil: activity = .idle
        case .transient: activity = .retrying
        case .permanent(let reason): activity = .failed(reason)
        }
    }

    private func ranBesideTheLastRound(_ pass: CloudSyncPass) -> Bool {
        guard let lastRoundEndedAt else { return false }
        return pass.startDate < lastRoundEndedAt
    }

    /// There is a usable account, mirroring is set up, and no event has
    /// arrived to say anything about it.
    ///
    /// The state the row opens in is ``CloudSyncActivity/paused``, and a quiet
    /// launch — everything already uploaded, nothing new to fetch — posts no
    /// mirroring event at all. Without an explicit transition here, a store
    /// that was mirroring perfectly well went on saying "Sync Off" until
    /// something happened to sync.
    ///
    /// Only ever moves a resting row forward: a pass in flight, or one that
    /// left a problem standing, has more to say than this does.
    func ready() {
        guard activity == .disabled || activity == .paused else { return }
        activity = .idle
    }

    /// Sync is off because this launch's store cannot mirror at all.
    ///
    /// See ``CloudSyncActivity/disabled`` for why that is not ``paused()``.
    func disabled() {
        forgetRound()
        activity = .disabled
    }

    /// Sync is off because this device has no account it can use.
    func paused() {
        forgetRound()
        activity = .paused
    }

    /// Sync is off, so the round in flight is over whether or not its ends
    /// come. One that still comes is an end with no beginning on record.
    private func forgetRound() {
        eventsInFlight.removeAll()
        roundProblem = nil
        lastRoundEndedAt = nil
    }
}
