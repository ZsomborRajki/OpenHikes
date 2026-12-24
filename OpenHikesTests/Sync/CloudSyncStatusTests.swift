//
//  CloudSyncStatusTests.swift
//  OpenHikesTests
//
//  Whether the settings screen can still be told sync went wrong.
//
//  `didSendChanges` always follows `sentRecordZoneChanges`, so a failure
//  raised while sending was immediately overwritten by the event after it:
//  "Sync Problem" and its warning icon were unreachable outside one throw
//  path, and a failed pass still stamped a fresh "last synced" time. These
//  cases pin the bracket rather than the strings. Each event is named, as
//  mirroring names it; `CloudSyncEventMatchingTests` holds the ones that
//  overlap.
//

import Foundation
@testable import OpenHikes
import SwiftUI
import Testing

@MainActor
@Suite("Cloud sync status")
struct CloudSyncStatusTests {
    @Test("A pass that raised nothing finishes clean and stamps its time")
    func cleanPassGoesIdle() {
        let status = CloudSyncStatus()
        status.account = .available
        let event = CloudSyncPass.beginningNow()
        status.began(event)
        #expect(status.activity == .working)

        status.finished(event)

        #expect(status.activity == .idle)
        #expect(status.lastSyncedAt != nil)
    }

    /// The headline regression: the event that ends the round must not erase
    /// the failure another event in it raised a moment earlier.
    @Test("A failure survives the event that ends the round")
    func failureSurvivesFinish() {
        let status = CloudSyncStatus()
        status.account = .available
        let failing = CloudSyncPass.beginningNow(), clean = CloudSyncPass.beginningNow()
        status.began(failing)
        status.began(clean)
        status.failed(failing, reason: "Out of iCloud storage")
        status.finished(clean)

        #expect(status.activity == .failed("Out of iCloud storage"))
        #expect(status.title == "Sync Problem")
        #expect(status.detail == "Out of iCloud storage")
    }

    /// Claiming a sync time for a pass that failed is what made the row read
    /// "Synced with iCloud" over data that never left the device.
    @Test("A failed pass does not claim a sync time it did not earn")
    func failedPassStampsNoTime() {
        let status = CloudSyncStatus()
        let event = CloudSyncPass.beginningNow()
        status.began(event)
        status.failed(event, reason: "Zone missing")

        #expect(status.lastSyncedAt == nil)
    }

    /// A pass the network cut short transferred nothing, so it has no more
    /// claim on "last synced" than a permanent failure does.
    @Test("A transient failure does not claim a sync time it did not earn")
    func transientPassStampsNoTime() {
        let status = CloudSyncStatus()
        status.account = .available
        let event = CloudSyncPass.beginningNow()
        status.began(event)
        status.retrying(event)

        #expect(status.activity == .retrying)
        #expect(status.lastSyncedAt == nil)
        #expect(status.title == "Waiting for iCloud")
    }

    /// And it does not roll back the time an earlier pass did earn.
    @Test("A transient failure leaves an earned sync time alone")
    func transientPassKeepsThePreviousTime() throws {
        let status = CloudSyncStatus()
        status.account = .available
        let first = CloudSyncPass.beginningNow(), second = CloudSyncPass.beginningNow()
        status.began(first)
        status.finished(first)
        let earned = try #require(status.lastSyncedAt)

        status.began(second)
        status.retrying(second)

        #expect(status.lastSyncedAt == earned)
        #expect(status.activity == .retrying)
        #expect(status.detail.contains("Last synced"))
    }

    /// A setup that runs again later in a launch, as mirroring's does after
    /// it resets, settles the row and leaves the time the last import or
    /// export earned where it was.
    @Test("A pass that is not a sync settles the row and keeps the earned time")
    func unstampedPassKeepsThePreviousTime() throws {
        let status = CloudSyncStatus()
        status.account = .available
        let sync = CloudSyncPass.beginningNow(), setup = CloudSyncPass.beginningNow()
        status.began(sync)
        status.finished(sync)
        let earned = try #require(status.lastSyncedAt)

        status.began(setup)
        #expect(status.activity == .working)
        status.finished(setup, stampingSync: false)

        #expect(status.activity == .idle)
        #expect(status.lastSyncedAt == earned)
        #expect(status.detail.contains("Last synced"))
    }

    /// "Waiting for iCloud" is not "Sync Problem": there is nothing for the
    /// user to do, and the retry that succeeds is silent.
    @Test("A transient failure is not reported as a problem")
    func transientPassIsNotAFailure() {
        let status = CloudSyncStatus()
        status.account = .available
        let event = CloudSyncPass.beginningNow()
        status.began(event)
        status.retrying(event)

        #expect(status.title != "Sync Problem")
        #expect(status.title != "Synced with iCloud")
    }

    /// Within one round the actionable problem wins, in either order: a full
    /// iCloud account is not made better by a dropped connection beside it.
    @Test("A permanent failure outranks a transient one in the same round", arguments: [true, false])
    func permanentFailureOutranksTransient(permanentEndsFirst: Bool) {
        let status = CloudSyncStatus()
        status.account = .available
        let refused = CloudSyncPass.beginningNow(), dropped = CloudSyncPass.beginningNow()
        status.began(refused)
        status.began(dropped)
        if permanentEndsFirst {
            status.failed(refused, reason: "Out of iCloud storage")
            status.retrying(dropped)
        } else {
            status.retrying(dropped)
            status.failed(refused, reason: "Out of iCloud storage")
        }

        #expect(status.activity == .failed("Out of iCloud storage"))
        #expect(status.lastSyncedAt == nil)
    }

    /// One dropped connection must not leave the row waiting forever.
    @Test("The next pass clears the last one's transient failure")
    func nextPassClearsTheTransientFailure() {
        let status = CloudSyncStatus()
        status.account = .available
        let dropped = CloudSyncPass.beginningNow(), next = CloudSyncPass.beginningNow()
        status.began(dropped)
        status.retrying(dropped)

        status.began(next)
        status.finished(next)

        #expect(status.activity == .idle)
        #expect(status.lastSyncedAt != nil)
    }

    /// A failure outlives its own pass, but not the next attempt — otherwise
    /// one bad pass would leave the row saying "Sync Problem" forever.
    @Test("The next pass clears the last one's failure")
    func nextPassClearsTheFailure() {
        let status = CloudSyncStatus()
        status.account = .available
        let refused = CloudSyncPass.beginningNow(), next = CloudSyncPass.beginningNow()
        status.began(refused)
        status.failed(refused, reason: "Zone missing")

        status.began(next)
        status.finished(next)

        #expect(status.activity == .idle)
        #expect(status.lastSyncedAt != nil)
    }

    /// A problem the last account had says nothing about the next one.
    @Test("Losing the account clears a failure raised before it")
    func losingTheAccountClearsTheFailure() {
        let status = CloudSyncStatus()
        status.account = .available
        let refused = CloudSyncPass.beginningNow()
        status.began(refused)
        status.failed(refused, reason: "Zone missing")

        status.accountLost()

        #expect(status.activity == .idle)
    }

    /// A launch with nothing to carry posts no mirroring event at all, so the
    /// account is all the row has to go by.
    @Test("A usable account with no event to report says it is synced")
    func usableAccountNeedsNoEvent() {
        let status = CloudSyncStatus()
        status.account = .available

        #expect(status.activity == .idle)
        #expect(status.title == "Synced with iCloud")
        // A usable account is not a sync: nothing has come back with a time to
        // show, so the row must not invent one.
        #expect(status.lastSyncedAt == nil)
        #expect(status.detail == "Your hikes are kept in your private iCloud storage.")
    }

    /// Mirroring carries a photo's metadata and never its file, so a pass in
    /// flight must not promise the pictures are on their way to iCloud.
    @Test("A pass under way says it moves photo details, not photos")
    func workingNamesPhotoDetails() {
        let status = CloudSyncStatus()
        status.account = .available

        status.began(.beginningNow())

        #expect(status.detail == "Sending and receiving your hikes and photo details.")
    }

    /// A launch that never mirrors asks iCloud nothing, so the account stays
    /// `.unknown` forever. Ranking it above the row's answer left the section
    /// reading "Checking iCloud…" for the rest of the session.
    @Test("A launch that cannot mirror settles the row without asking iCloud")
    func disabledSettlesTheRow() {
        let status = CloudSyncStatus()

        status.disabled()

        #expect(status.account == .unknown)
        #expect(status.activity == .disabled)
        #expect(status.title == "Sync Off")
        #expect(status.detail == "Your hikes stay on this device only.")
    }

    /// No account outranks whatever the engine last managed to do: there is
    /// nothing actionable in "Sync Problem" when the real answer is "sign in".
    @Test("A missing account outranks the activity")
    func accountOutranksActivity() {
        let status = CloudSyncStatus()
        status.account = .noAccount
        let event = CloudSyncPass.beginningNow()
        status.began(event)
        status.failed(event, reason: "Zone missing")

        #expect(status.title == "No Apple Account")
    }

    @Test("each state has the symbol and the color its words call for")
    func symbolGoesWithTheWords() {
        let status = CloudSyncStatus()
        let warning = "exclamationmark.icloud.fill", arrows = "arrow.trianglehead.2.clockwise.rotate.90.icloud.fill"
        func expectSymbol(_ name: String, _ color: Color, over title: String) {
            #expect(status.row.title == title)
            #expect(status.row.symbolName == name, "\(title)")
            #expect(status.row.symbolColor == color, "\(title)")
        }

        expectSymbol("icloud.fill", .secondary, over: "Checking iCloud…")
        status.account = .notReady
        expectSymbol(warning, .orange, over: "iCloud Isn’t Ready")
        status.account = .noAccount
        expectSymbol(warning, .orange, over: "No Apple Account")
        status.account = .restricted
        expectSymbol(warning, .orange, over: "iCloud Restricted")

        status.account = .available
        expectSymbol("checkmark.icloud.fill", .accentColor, over: "Synced with iCloud")
        status.activity = .working
        expectSymbol(arrows, .accentColor, over: "Syncing…")
        status.activity = .retrying
        expectSymbol(arrows, .secondary, over: "Waiting for iCloud")
        status.activity = .failed("Zone missing")
        expectSymbol(warning, .orange, over: "Sync Problem")
        status.activity = .disabled
        expectSymbol("icloud.slash.fill", .secondary, over: "Sync Off")
    }

    /// A checkmark over "Restart to Apply" says that all is synced.
    @Test(
        "a switch that waits for a relaunch outranks every other state, in the symbol too",
        arguments: [CloudAccountStatus.available, .noAccount, .notReady, .restricted, .unknown],
        [CloudSyncActivity.disabled, .failed("Zone missing"), .idle, .retrying, .working]
    )
    func pendingRelaunchOutranksEverything(account: CloudAccountStatus, activity: CloudSyncActivity) {
        let status = CloudSyncStatus()
        status.account = account
        status.activity = activity
        status.pendingRelaunch = true

        #expect(status.row == CloudSyncStatus.Row(
            title: "Restart to Apply",
            detail: "Quit and reopen OpenHikes to finish changing this setting.",
            symbolName: "arrow.clockwise.icloud.fill",
            symbolColor: .secondary
        ))
    }
}

private extension CloudSyncPass {
    /// A pass whose beginning the status hears, so when it began is never
    /// read. `CloudSyncEventMatchingTests` holds the ends that arrive without
    /// one.
    static func beginningNow() -> CloudSyncPass {
        CloudSyncPass(id: UUID(), startDate: .now)
    }
}
