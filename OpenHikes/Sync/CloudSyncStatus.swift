//
//  CloudSyncStatus.swift
//  OpenHikes
//
//  What the settings screen says about sync, and the only place that decides
//  how.
//

import CloudKit
import Foundation
import Observation
import OpenHikesData
import SwiftUI

/// Whether iCloud is usable at all. Not `CKAccountStatus` itself, two of whose
/// cases mean "ask again later", and the row has nothing to say about the
/// difference.
nonisolated enum CloudAccountStatus: Equatable, Sendable {
    case available
    case noAccount
    /// Every question ``CloudSyncCoordinator`` had was asked, the last answer
    /// still could not tell, and nothing has synced since the first. No single
    /// read says this.
    case notReady
    case restricted
    /// No answer yet: before the first one, and after one that could not tell
    /// while another question is owed.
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
    /// storage fell back to memory. Nothing asks iCloud about an account on
    /// such a launch, so the row answers from here and waits for none.
    case disabled
    /// Something waiting will not fix.
    case failed(String)
    case idle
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
    /// Opens at rest, because mirroring posts no event on a launch with nothing
    /// to carry: a usable account is then all the row has to go by.
    var activity: CloudSyncActivity = .idle
    var lastSyncedAt: Date?

    /// See ``CloudSyncCoordinator/pendingRelaunch``. Outranks everything else
    /// the row could say: a store that mirrors while the switch reads off is
    /// not "Synced with iCloud".
    var pendingRelaunch = false

    /// The mirroring events that have begun and not yet ended.
    ///
    /// One that never ended would hold the row on "Syncing…" until
    /// ``accountLost()`` or ``disabled()`` forgot it. That mirroring posts an
    /// end for every event is assumed, not watched.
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

    var title: String { row.title }
    var detail: String { row.detail }

    /// All that the row shows, from one switch, so that its symbol cannot
    /// answer from another state than its words.
    struct Row: Equatable {
        let title: String
        let detail: String
        let symbolName: String
        let symbolColor: Color
    }

    var row: Row {
        switch (pendingRelaunch, activity, account) {
        case (true, _, _):
            Row(
                title: String(localized: "Restart to Apply"),
                detail: String(localized: "Quit and reopen OpenHikes to finish changing this setting."),
                symbolName: "arrow.clockwise.icloud.fill",
                symbolColor: .secondary
            )
        // Ahead of the account, which stays `.unknown` on a launch that does
        // not mirror: "Checking iCloud…" would never end.
        case (_, .disabled, _):
            Row(
                title: String(localized: "Sync Off"),
                detail: String(localized: "Your hikes stay on this device only."),
                symbolName: "icloud.slash.fill",
                symbolColor: .secondary
            )
        case (_, _, .unknown):
            Row(
                title: String(localized: "Checking iCloud…"),
                detail: String(localized: "Asking iCloud whether it’s available on this device."),
                symbolName: "icloud.fill",
                symbolColor: .secondary
            )
        case (_, _, .notReady):
            Row(
                title: String(localized: "iCloud Isn’t Ready"),
                detail: String(localized: """
                    OpenHikes tries again each time you open it. If the problem continues, \
                    check your Apple Account in the Settings app.
                    """),
                symbolName: "exclamationmark.icloud.fill",
                symbolColor: .orange
            )
        case (_, _, .noAccount):
            Row(
                title: String(localized: "No Apple Account"),
                detail: String(
                    localized: "Sign in to iCloud in the Settings app to sync your hikes across your devices."
                ),
                symbolName: "exclamationmark.icloud.fill",
                symbolColor: .orange
            )
        case (_, _, .restricted):
            Row(
                title: String(localized: "iCloud Restricted"),
                detail: String(localized: "This device’s settings don’t allow iCloud, so hikes stay on this device."),
                symbolName: "exclamationmark.icloud.fill",
                symbolColor: .orange
            )
        case (_, .failed(let reason), .available):
            Row(
                title: String(localized: "Sync Problem"),
                detail: reason,
                symbolName: "exclamationmark.icloud.fill",
                symbolColor: .orange
            )
        case (_, .idle, .available):
            Row(
                title: String(localized: "Synced with iCloud"),
                // With no time to show, only where the hikes are: the
                // section's footer already says what stays on the device.
                detail: lastSyncedAt.map { date in
                    String(localized: "Last synced \(HikeFormat.timestamp(date)).")
                } ?? String(localized: "Your hikes are kept in your private iCloud storage."),
                symbolName: "checkmark.icloud.fill",
                symbolColor: .accentColor
            )
        case (_, .retrying, .available):
            Row(
                title: String(localized: "Waiting for iCloud"),
                detail: lastSyncedAt.map { date in
                    String(localized: """
                        iCloud hasn’t finished this yet. It will catch up on its own. \
                        Last synced \(HikeFormat.timestamp(date)).
                        """)
                } ?? String(localized: "iCloud hasn’t finished this yet. It will catch up on its own."),
                symbolName: "arrow.trianglehead.2.clockwise.rotate.90.icloud.fill",
                // Not the accent color of a finished pass, and not orange,
                // because there is nothing to fix.
                symbolColor: .secondary
            )
        case (_, .working, .available):
            Row(
                title: String(localized: "Syncing…"),
                detail: String(localized: "Sending and receiving your hikes and photo details."),
                symbolName: "arrow.trianglehead.2.clockwise.rotate.90.icloud.fill",
                symbolColor: .accentColor
            )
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

    /// This launch's store cannot mirror: see ``CloudSyncActivity/disabled``.
    func disabled() {
        forgetRound()
        activity = .disabled
    }

    /// This device has no account it can use, which the row says from
    /// ``account``.
    func accountLost() {
        forgetRound()
        activity = .idle
    }

    /// The round is over whether or not its ends come. One that still comes is
    /// an end with no beginning on record.
    private func forgetRound() {
        eventsInFlight.removeAll()
        roundProblem = nil
        lastRoundEndedAt = nil
    }
}
