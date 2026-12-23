//
//  CloudSyncStatus.swift
//  OpenHikes
//
//  What the settings screen says about sync, and the only place that decides
//  how. Apart from ``CloudSyncCoordinator``, so that a suite can drive it
//  without a container.
//

import CloudKit
import Foundation
import Observation
import OpenHikesData

/// Whether iCloud is usable at all. Not `CKAccountStatus` itself, two of whose
/// cases mean "ask again later", and the row has nothing to say about the
/// difference.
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

nonisolated enum CloudSyncActivity: Equatable, Sendable {
    /// This launch's store was not built to mirror: the switch is off, or
    /// storage fell back to memory.
    ///
    /// Not ``paused``, because nothing asks iCloud about an account on such a
    /// launch, so the row answers from here and waits for none.
    case disabled
    /// Something waiting will not fix.
    case failed(String)
    case idle
    /// There is no Apple Account this device can sync with.
    case paused
    /// A round ended on a failure mirroring clears itself.
    ///
    /// Not ``idle``, because nothing was transferred, and not ``failed(_:)``,
    /// because there is nothing for the hiker to do.
    case retrying
    case working
}

@MainActor
@Observable
final class CloudSyncStatus {
    var account: CloudAccountStatus = .unknown
    var activity: CloudSyncActivity = .paused
    var lastSyncedAt: Date?

    /// See ``CloudSyncCoordinator/pendingRelaunch``. Outranks everything else
    /// the row could say: a store that mirrors while the switch reads off is
    /// not "Synced with iCloud".
    var pendingRelaunch = false

    /// The mirroring events that have begun and not yet ended.
    ///
    /// One that never ended would hold the row on "Syncing…" until ``paused()``
    /// or ``disabled()`` forgot it. That mirroring posts an end for every event
    /// is assumed, not watched.
    private var eventsInFlight: Set<UUID> = []

    /// When the last round ended, for placing an end with no beginning on
    /// record (``end(_:raising:)``). `nil` before the first, and once
    /// ``forgetRound()`` has run.
    ///
    /// Stamped as the end is heard, a moment after it was posted, so an event
    /// that began in between is taken as part of the round. That mistake keeps
    /// a failure, where the other would lose one.
    private var lastRoundEndedAt: Date?

    /// The worst thing the round under way has raised, or the last round, once
    /// it is over.
    ///
    /// A round is the events that overlap: it opens when one begins with none
    /// in flight, and closes when the last of them ends, which is when the row
    /// settles on what this holds. So the order they end in changes nothing,
    /// and a clean end cannot erase what another event in its round raised.
    private var roundProblem: RoundProblem?

    /// A permanent failure outranks a transient one in the same round, because
    /// the hiker can act on it.
    private enum RoundProblem {
        case transient
        case permanent(String)
    }

    var title: String {
        if pendingRelaunch { return String(localized: "Restart to Apply") }
        // Ahead of the account, which stays `.unknown` on a launch that does
        // not mirror: "Checking iCloud…" would never end.
        if activity == .disabled { return activityTitle }
        switch account {
        case .available: return activityTitle
        case .noAccount: return String(localized: "No Apple Account")
        case .restricted: return String(localized: "iCloud Restricted")
        case .unknown: return String(localized: "Checking iCloud…")
        }
    }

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
            // With no time to show, only where the hikes are: the section's
            // footer already says what stays on the device.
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

    /// The first event of a round clears what the last round raised, so that a
    /// failure outlives its own round and not the next attempt.
    func began(_ pass: CloudSyncPass) {
        if eventsInFlight.isEmpty { roundProblem = nil }
        eventsInFlight.insert(pass.id)
        activity = .working
    }

    /// Ends an event that raised nothing.
    ///
    /// - Parameter stampingSync: whether it was an import or an export. Those
    ///   stamp the time whether or not they carried anything and whatever else
    ///   their round raised, because the time says when this device and iCloud
    ///   last agreed. A setup leaves it.
    func finished(_ pass: CloudSyncPass, stampingSync: Bool = true) {
        if stampingSync { lastSyncedAt = .now }
        end(pass, raising: nil)
    }

    /// Ends an event on a failure waiting will not fix.
    func failed(_ pass: CloudSyncPass, reason: String) {
        end(pass, raising: .permanent(reason))
    }

    /// Ends an event on a failure mirroring will retry: nothing was
    /// transferred.
    func retrying(_ pass: CloudSyncPass) {
        end(pass, raising: .transient)
    }

    /// Ends `pass`, and settles the row if it was the last of its round.
    ///
    /// An end with no beginning on record joins the round in flight. With none
    /// in flight, it is placed by when it began: before the last round ended,
    /// it ran beside that round and joins it, so that its success cannot clear
    /// a failure the round raised. Later than that, it is a round of its own.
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

    /// There is a usable account, and no event has said anything yet. A launch
    /// with nothing to carry posts none, so without this the row would go on
    /// saying "Sync Off".
    ///
    /// Only moves a resting row: an event in flight, or a problem left
    /// standing, has more to say.
    func ready() {
        guard activity == .disabled || activity == .paused else { return }
        activity = .idle
    }

    /// This launch's store cannot mirror: see ``CloudSyncActivity/disabled``.
    func disabled() {
        forgetRound()
        activity = .disabled
    }

    /// This device has no account it can use.
    func paused() {
        forgetRound()
        activity = .paused
    }

    /// The round is over whether or not its ends come. One that still comes is
    /// an end with no beginning on record.
    private func forgetRound() {
        eventsInFlight.removeAll()
        roundProblem = nil
        lastRoundEndedAt = nil
    }
}
