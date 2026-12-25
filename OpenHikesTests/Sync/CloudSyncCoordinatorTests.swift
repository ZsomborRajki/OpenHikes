//
//  CloudSyncCoordinatorTests.swift
//  OpenHikesTests
//
//  Whether the hiker wants sync, and whether the switch has taken effect. A
//  `ModelConfiguration` decides whether it mirrors when it is built, so until
//  the next launch the switch describes a store that does not exist yet.
//  `CloudSyncRecordingTests` has why the store is not rebuilt instead.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("Cloud sync coordinator")
struct CloudSyncCoordinatorTests {
    private static func coordinator(
        defaults: UserDefaults,
        isSyncingThisLaunch: Bool
    ) -> CloudSyncCoordinator {
        CloudSyncCoordinator(
            defaults: defaults,
            isSyncingThisLaunch: isSyncingThisLaunch,
            storageIsDurable: true
        )
    }

    @Test("sync is on unless the user has said otherwise")
    func enabledByDefault() {
        let defaults = Scratch.defaults()
        #expect(SettingsSwitch.cloudSync.initial)
        #expect(CloudSyncCoordinator.isEnabled(in: defaults))
        #expect(Self.coordinator(defaults: defaults, isSyncingThisLaunch: true).isEnabled)
    }

    @Test("turning sync off is remembered for the launch that acts on it")
    func disablingPersists() {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)

        coordinator.isEnabled = false

        #expect(defaults.bool(forKey: SettingsSwitch.cloudSync.key) == false)
        #expect(!CloudSyncCoordinator.isEnabled(in: defaults))
        // What the next launch would build its container with.
        let relaunched = Self.coordinator(defaults: defaults, isSyncingThisLaunch: false)
        #expect(!relaunched.isEnabled)
        #expect(!relaunched.pendingRelaunch)
    }

    @Test("a switch that this launch's store cannot honour asks for a relaunch")
    func flippingOffAsksForARelaunch() {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)
        #expect(!coordinator.pendingRelaunch)

        coordinator.isEnabled = false

        #expect(coordinator.pendingRelaunch)
        #expect(coordinator.status.pendingRelaunch)
        #expect(coordinator.status.title == "Restart to Apply")
    }

    @Test("turning sync back on asks for the same relaunch")
    func flippingOnAsksForARelaunch() {
        let defaults = Scratch.defaults()
        defaults.set(false, forKey: SettingsSwitch.cloudSync.key)
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: false)
        #expect(!coordinator.pendingRelaunch)

        coordinator.isEnabled = true

        #expect(coordinator.pendingRelaunch)
        #expect(coordinator.status.detail.contains("reopen"))
    }

    @Test("flipping the switch back clears the request")
    func flippingBackClearsTheRequest() {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)

        coordinator.isEnabled = false
        coordinator.isEnabled = true

        #expect(!coordinator.pendingRelaunch)
        #expect(!coordinator.status.pendingRelaunch)
    }

    /// The in-memory fallback does not mirror, whatever the switch says.
    @Test("a non-durable store never claims to be syncing")
    func fallbackStorageIsNeverSyncing() {
        let defaults = Scratch.defaults()
        let coordinator = CloudSyncCoordinator(
            defaults: defaults,
            isSyncingThisLaunch: true,
            storageIsDurable: false
        )

        // The switch still reads on, and this launch does not honor it, so it is
        // a pending change.
        #expect(coordinator.isEnabled)
        #expect(coordinator.pendingRelaunch)
    }

    /// The key-value store is real iCloud even in a test host, so the
    /// coordinator of the app that hosts these bundles must never start
    /// mirroring settings.
    @Test(
        "the test host never mirrors settings to a real iCloud account",
        arguments: [true, false]
    )
    func settingsMirrorStaysOffUnderTests(enabled: Bool) {
        let defaults = Scratch.defaults()
        defaults.set(enabled, forKey: SettingsSwitch.cloudSync.key)
        let mirror = SyncedSettingsMirror(defaults: defaults)
        let coordinator = CloudSyncCoordinator(
            defaults: defaults,
            isSyncingThisLaunch: enabled,
            settings: mirror
        )

        coordinator.start()
        #expect(!mirror.isRunning)

        // And the switch cannot talk it into starting either.
        coordinator.isEnabled.toggle()
        #expect(!mirror.isRunning)
    }

    @Test("a transient mirroring failure does not advance the sync time")
    func transientOutcomeKeepsTheSyncTime() throws {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)
        coordinator.status.account = .available

        coordinator.applyPass(ending: .succeeded)
        let earned = try #require(coordinator.status.lastSyncedAt)

        coordinator.applyPass(ending: .transientFailure("The Internet connection appears to be offline."))

        #expect(coordinator.status.lastSyncedAt == earned)
        #expect(coordinator.status.activity == .retrying)
        #expect(coordinator.status.title != "Synced with iCloud")
    }

    @Test("a transient mirroring failure never stamps a first sync time")
    func transientOutcomeStampsNoFirstSyncTime() {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)
        coordinator.status.account = .available

        coordinator.applyPass(ending: .transientFailure("Request rate limited."))

        #expect(coordinator.status.lastSyncedAt == nil)
    }

    /// Core Data configuring its mirror is not a sync, and on a first launch it
    /// finishes before the first import has begun.
    @Test("a finished setup settles the row without a sync time, and the import that follows stamps one")
    func setUpThenImportStampsOnlyTheImport() {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)
        coordinator.status.account = .available
        let setup = CloudSyncPass(id: UUID(), startDate: .now)

        coordinator.apply(CloudSyncEvent(pass: setup, outcome: .began))
        #expect(coordinator.status.activity == .working, "setting up shows as syncing")
        coordinator.apply(CloudSyncEvent(pass: setup, outcome: .setUpFinished))
        #expect(coordinator.status.lastSyncedAt == nil)
        #expect(coordinator.status.activity == .idle)

        coordinator.applyPass(ending: .imported)
        #expect(coordinator.status.lastSyncedAt != nil)
        #expect(coordinator.status.activity == .idle)
    }

    @Test("a finished setup followed by a failed import stamps nothing and shows the failure")
    func setUpThenFailedImportStampsNothing() {
        let defaults = Scratch.defaults()
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: true)
        coordinator.status.account = .available

        coordinator.applyPass(ending: .setUpFinished)
        coordinator.applyPass(ending: .failed("The operation couldn’t be completed."))

        #expect(coordinator.status.lastSyncedAt == nil)
        #expect(coordinator.status.activity == .failed("The operation couldn’t be completed."))
    }

    /// The row answers from the account, so a launch that does not mirror has
    /// to settle it too, or the row reads "Checking iCloud…" for good.
    @Test("a launch with sync switched off says so instead of checking iCloud")
    func disabledLaunchSettlesTheRow() {
        let defaults = Scratch.defaults()
        defaults.set(false, forKey: SettingsSwitch.cloudSync.key)
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: false)

        coordinator.start()

        #expect(!coordinator.pendingRelaunch)
        #expect(coordinator.status.activity == .disabled)
        #expect(coordinator.status.title == "Sync Off")
        #expect(coordinator.status.detail == "Your hikes stay on this device only.")
    }

    @Test("coming back to a switched-off launch keeps saying the same thing")
    func returningToADisabledLaunchSaysTheSameThing() {
        let defaults = Scratch.defaults()
        defaults.set(false, forKey: SettingsSwitch.cloudSync.key)
        let coordinator = Self.coordinator(defaults: defaults, isSyncingThisLaunch: false)
        coordinator.start()

        coordinator.sceneDidBecomeActive()

        #expect(coordinator.status.title == "Sync Off")
    }

    /// The account check has to run off the main thread: the first
    /// `CKContainer` in a process shakes hands with CloudKit's daemon,
    /// synchronously. Asked through the seam, because a real container needs
    /// that daemon and a connection.
    @Test("work that must leave the main thread actually leaves it")
    func offMainThreadLeavesTheMainThread() async {
        // `pthread_main_np`, because Swift makes `Thread.isMainThread`
        // unavailable from an `async` context.
        #expect(pthread_main_np() != 0, "the bug needs a main-actor caller to reproduce")

        let ranOnMainThread = await CloudSyncCoordinator.offMainThread {
            pthread_main_np() != 0
        }

        #expect(!ranOnMainThread)
    }
}

private extension CloudSyncCoordinator {
    /// One mirroring event with nothing overlapping it.
    /// `CloudSyncEventMatchingTests` holds the events that overlap.
    func applyPass(ending outcome: CloudSyncOutcome) {
        let pass = CloudSyncPass(id: UUID(), startDate: .now)
        apply(CloudSyncEvent(pass: pass, outcome: .began))
        apply(CloudSyncEvent(pass: pass, outcome: outcome))
    }
}
