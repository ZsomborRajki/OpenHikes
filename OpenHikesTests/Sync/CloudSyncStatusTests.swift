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

    /// Turning sync off is an answer in itself, not a failure left standing.
    @Test("Pausing clears a failure raised before it")
    func pausingClearsTheFailure() {
        let status = CloudSyncStatus()
        status.account = .available
        let refused = CloudSyncPass.beginningNow(), next = CloudSyncPass.beginningNow()
        status.began(refused)
        status.failed(refused, reason: "Zone missing")

        status.paused()
        #expect(status.activity == .paused)

        status.began(next)
        status.finished(next)
        #expect(status.activity == .idle)
    }

    /// The row opens paused, and a launch with nothing to carry posts no
    /// mirroring event at all — so without this transition the section said
    /// "Sync Off" about a store that was mirroring the whole time.
    @Test("A usable account with no event to report says it is synced")
    func readyGoesIdleWithoutAnEvent() {
        let status = CloudSyncStatus()
        status.account = .available

        status.ready()

        #expect(status.activity == .idle)
        #expect(status.title == "Synced with iCloud")
        // Being ready is not having synced: nothing has come back with a time
        // to show, so the row must not invent one.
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

    /// A foregrounding re-runs the account check, so this arrives on top of
    /// whatever the last pass left behind. It has less to say than any of it.
    @Test(
        "Being ready does not overwrite what a pass has already said",
        arguments: [CloudSyncActivity.failed("Zone missing"), .retrying, .working]
    )
    func readyLeavesAPassAlone(activity: CloudSyncActivity) {
        let status = CloudSyncStatus()
        status.account = .available
        let event = CloudSyncPass.beginningNow()
        status.began(event)
        switch activity {
        case .failed(let reason): status.failed(event, reason: reason)
        case .retrying: status.retrying(event)
        default: break
        }

        status.ready()

        #expect(status.activity == activity)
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

    /// And turning it back on is the one thing that gets it moving again,
    /// without needing an event either.
    @Test("A disabled row can be told it is ready")
    func disabledRowCanBecomeReady() {
        let status = CloudSyncStatus()
        status.disabled()
        status.account = .available

        status.ready()

        #expect(status.activity == .idle)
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
}

private extension CloudSyncPass {
    /// A pass whose beginning the status hears, so when it began is never
    /// read. `CloudSyncEventMatchingTests` holds the ends that arrive without
    /// one.
    static func beginningNow() -> CloudSyncPass {
        CloudSyncPass(id: UUID(), startDate: .now)
    }
}
