//
//  CloudSyncCoordinator.swift
//  OpenHikes
//
//  Reports on sync and keeps the hiker's switch for it. SwiftData does the
//  syncing.
//
//  A container's `ModelConfiguration` is fixed for its life, so the switch
//  takes effect at the next launch, and ``pendingRelaunch`` has the settings
//  screen say so. The container is not rebuilt in place: see *Settled
//  decisions* in `AGENTS.md`, and `CloudSyncRecordingTests`.
//
//  An account that came back `.unknown` is asked about again
//  (``accountRetryDelays``), because nothing posts `CKAccountChanged` after a
//  read that failed or could not tell.
//

import CloudKit
import CoreData
import Foundation
import Observation
import os
import SwiftData

@MainActor
@Observable
final class CloudSyncCoordinator {
    nonisolated private static let logger = Logger(subsystem: "OpenHikes", category: "CloudSync")

    /// Spelled out, and not `CKContainer.default()`, so that it matches the
    /// entitlement literally. Mirroring takes its container from the
    /// entitlement and never reads this. The account check and
    /// ``CloudKitCommunityTransport`` do.
    nonisolated static let containerIdentifier = "iCloud.tappium.com.OpenHikes"

    let status: CloudSyncStatus

    /// The hiker's switch, read at launch by whoever builds the container.
    ///
    /// On by default, or a phone restored from a backup would show an empty
    /// list until its owner found a switch.
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: SettingsSwitch.cloudSync.key)
            updateSettingsMirror()
            refreshStatus()
        }
    }

    /// Whether the switch and this launch's container disagree, which only a
    /// relaunch settles.
    var pendingRelaunch: Bool { isEnabled != isSyncingThisLaunch }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageIsDurable: Bool
    /// What the container was actually built with: see ``pendingRelaunch``.
    @ObservationIgnored private let isSyncingThisLaunch: Bool
    /// Asks about the account. In the app it builds the `CKContainer` as well,
    /// which is why it is a closure: see ``accountStatus(making:)``.
    @ObservationIgnored private let readAccount: @Sendable () async -> CloudAccountStatus
    /// An injected read reaches no daemon, so ``canReadAccount`` lets it past
    /// the guard that keeps the real one away from the test host.
    @ObservationIgnored private let accountReadIsInjected: Bool
    /// `Task.sleep` in the app, and a clock the suite moves by hand under test.
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let settings: SyncedSettingsMirror
    @ObservationIgnored private var eventObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var accountObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var accountTask: Task<Void, Never>?
    /// The wait before the next question about an `.unknown` account, if one is
    /// owed. Every refresh cancels it and asks afresh.
    @ObservationIgnored private var accountRetry: Task<Void, Never>?
    /// An `.unknown` answer counts only from the latest check: an earlier one
    /// is answered by the check queued behind it.
    @ObservationIgnored private var accountCheck = 0
    /// Whether an import or an export went through since the questions began.
    /// Only a usable account syncs, so the row may not end on `.notReady` over
    /// one, however often the read itself fails.
    @ObservationIgnored private var hasSyncedSinceAsking = false
    /// What ``afterImports(_:)`` was handed, while this launch may run it.
    @ObservationIgnored private var importAction: (() -> Void)?

    /// How long to wait before each new question about an `.unknown` account.
    /// After the last, only a foregrounding or an account change asks again.
    static let accountRetryDelays: [Duration] = [.seconds(5), .seconds(30), .seconds(120)]

    /// For the call site that decides before there is a coordinator to ask: the
    /// container is built first.
    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.isOn(.cloudSync)
    }

    /// - Parameter isSyncingThisLaunch: Whether the container was built to
    ///   mirror. Not read again from `defaults`, because the two differ in the
    ///   very case ``pendingRelaunch`` is for.
    /// - Parameter storageIsDurable: False when ``OpenHikesModel`` fell back to
    ///   its in-memory container, which never mirrors.
    /// - Parameter accountStatus: Reads the account in place of CloudKit, for a
    ///   suite: a `CKContainer` cannot be faked.
    /// - Parameter clock: What the waits between questions about an `.unknown`
    ///   account are measured on.
    init(
        defaults: UserDefaults,
        isSyncingThisLaunch: Bool,
        storageIsDurable: Bool = true,
        settings: SyncedSettingsMirror? = nil,
        status: CloudSyncStatus = CloudSyncStatus(),
        cloudContainer: @autoclosure @escaping @Sendable () -> CKContainer = CKContainer(
            identifier: CloudSyncCoordinator.containerIdentifier
        ),
        accountStatus: (@Sendable () async -> CloudAccountStatus)? = nil,
        clock: some Clock<Duration> = ContinuousClock()
    ) {
        self.defaults = defaults
        self.isSyncingThisLaunch = isSyncingThisLaunch && storageIsDurable
        self.storageIsDurable = storageIsDurable
        self.status = status
        self.settings = settings ?? SyncedSettingsMirror(defaults: defaults)
        accountReadIsInjected = accountStatus != nil
        readAccount = accountStatus ?? { await Self.accountStatus(making: cloudContainer) }
        sleep = { try await clock.sleep(for: $0) }
        isEnabled = Self.isEnabled(in: defaults)
        status.pendingRelaunch = isEnabled != self.isSyncingThisLaunch
    }

    // MARK: - Lifecycle

    /// Starts reporting on what mirroring does. Reaches no iCloud account in a
    /// test host: see ``canSync``.
    func start() {
        updateSettingsMirror()
        guard canSync else {
            refreshStatus()
            return
        }
        observeMirroringEvents()
        observeAccountChanges()
        refreshStatus()
    }

    /// Matches the settings mirror to the switch at once. Settings need no
    /// relaunch, and turning the switch off has to stop them the moment it is
    /// turned off.
    private func updateSettingsMirror() {
        if canSync, isEnabled {
            settings.start()
        } else {
            settings.stop()
        }
    }

    /// For a hiker who signed in to iCloud in the Settings app and came back.
    /// Mirroring needs no nudge to fetch.
    func sceneDidBecomeActive() {
        refreshStatus()
    }

    /// Whether mirroring can run at all, whatever the switch says.
    private var canSync: Bool {
        storageIsDurable && !AppLaunchEnvironment.isRunningTests
    }

    /// Wherever mirroring can run, and under a suite that handed in its own
    /// read.
    private var canReadAccount: Bool {
        canSync || (storageIsDurable && accountReadIsInjected)
    }

    // MARK: - Observation

    /// Turns mirroring's events into what the settings row may say: see
    /// ``CloudSyncOutcome``.
    ///
    /// The `NSPersistentCloudKitContainer` SwiftData builds under a mirrored
    /// configuration posts these, though SwiftData hands out no reference to
    /// it. They are the only window onto sync there is, and say nothing about
    /// what was carried.
    private func observeMirroringEvents() {
        guard eventObserver == nil else { return }
        eventObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Core Data posts these from its own threads, so `queue: .main`
            // above is what makes the `assumeIsolated` below sound.
            //
            // Reduced here because `Event` is a class with an existential
            // `error`, and no test can construct one.
            guard let event = CloudSyncEvent(notification: notification) else { return }
            MainActor.assumeIsolated { self?.apply(event) }
        }
    }

    /// Not `private`, because no `NSPersistentCloudKitContainer.Event` can be
    /// constructed to post, so tests drive this directly.
    func apply(_ event: CloudSyncEvent) {
        switch event.outcome {
        case .began:
            status.began(event.pass)
        case .setUpFinished:
            status.finished(event.pass, stampingSync: false)
        case .imported, .succeeded:
            status.finished(event.pass)
            hasSyncedSinceAsking = true
            if status.account == .notReady {
                stopAsking()
                status.account = .available
            }
            if event.outcome == .imported { importWentThrough() }
        case .transientFailure(let reason):
            Self.logger.error(
                "Transient iCloud mirroring error: \(reason, privacy: .public)"
            )
            // Mirroring retries these itself, so it is not a problem to report.
            // Nothing was transferred either, so it must not stamp a "last
            // synced" time.
            status.retrying(event.pass)
        case .failed(let reason):
            Self.logger.error("iCloud mirroring failed: \(reason, privacy: .public)")
            status.failed(event.pass, reason: reason)
        }
    }

    /// Runs `work` each time an import has gone through: only then is a hike
    /// that is missing one that iCloud does not have either.
    ///
    /// Never on a launch with no such import, as with sync off, nobody signed
    /// in or no network. Nor any more on a launch with the first import since
    /// there was no account: that takes the synced hikes off the device, and
    /// nothing says that one import brings them all back.
    ///
    /// To be asked as the launch begins: once that first import has been, a
    /// launch looks like any other.
    func afterImports(_ work: @escaping () -> Void) {
        importAction = work
    }

    private func importWentThrough() {
        if defaults.bool(forKey: SettingsKey.cloudAccountWasMissing) {
            defaults.removeObject(forKey: SettingsKey.cloudAccountWasMissing)
            importAction = nil
        }
        importAction?()
    }

    private func observeAccountChanges() {
        guard accountObserver == nil else { return }
        accountObserver = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
    }

    /// Re-reads what no event reports: the account, and whether the switch is
    /// waiting on a relaunch.
    ///
    /// Starts the questions about the account over.
    private func refreshStatus() {
        stopAsking()
        hasSyncedSinceAsking = false
        status.pendingRelaunch = pendingRelaunch
        // This launch's store does not mirror, whatever the account would say.
        // Said outright, because only the account check skipped here would ever
        // take the row off "Checking iCloud…".
        guard canReadAccount, isSyncingThisLaunch else {
            status.disabled()
            return
        }
        checkAccount(thenWaiting: Self.accountRetryDelays[...])
    }

    /// Cancels a retry that was waiting. An answer still on its way counts only
    /// if it can tell.
    private func stopAsking() {
        accountRetry?.cancel()
        accountRetry = nil
        accountCheck += 1
    }

    /// Asks behind whatever check is in flight, so that two cannot land out of
    /// order. If the answer is `.unknown` and this is still the latest check,
    /// waits the first of `delays` and asks again with the rest. With none left
    /// it settles the account.
    private func checkAccount(thenWaiting delays: ArraySlice<Duration>) {
        accountCheck += 1
        let check = accountCheck
        let previous = accountTask
        let read = readAccount
        accountTask = Task { [weak self] in
            await previous?.value
            let account = await read()
            guard let self else { return }
            guard account == .unknown else {
                status.account = account
                if !account.isUsable {
                    status.accountLost()
                    defaults.set(true, forKey: SettingsKey.cloudAccountWasMissing)
                }
                return
            }
            // `.unknown` is not a missing account: a round under way, or a
            // problem it raised, would be forgotten, and the next usable answer
            // would call the store synced over it.
            guard check == accountCheck else { return }
            // `.notReady` stands until something can tell, or every return to
            // the app would turn the row to "Checking iCloud…" and back.
            if status.account != .notReady { status.account = .unknown }
            // Switched off, nothing more is asked, and nothing is settled.
            guard isEnabled else { return }
            if let delay = delays.first {
                scheduleAccountRetry(after: delay, thenWaiting: delays.dropFirst())
            } else {
                status.account = hasSyncedSinceAsking ? .available : .notReady
            }
        }
    }

    /// For a suite to tell a retry that is waiting from one never scheduled.
    var isWaitingToAskAboutTheAccount: Bool { accountRetry != nil }

    /// Waits for the latest account check to land. For the suites.
    func accountCheckLanded() async {
        await accountTask?.value
    }

    private func scheduleAccountRetry(after delay: Duration, thenWaiting delays: ArraySlice<Duration>) {
        accountRetry = Task { [weak self, sleep] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled, let self else { return }
            accountRetry = nil
            checkAccount(thenWaiting: delays)
        }
    }

    /// Builds the container and asks about the account, both off the main
    /// thread: the first `CKContainer(identifier:)` in a process loads CloudKit
    /// and shakes hands with its daemon synchronously, which takes seconds on a
    /// fresh install.
    ///
    /// The container is not cached: CloudKit hands back the same instance for
    /// an identifier it has seen, so the cost is paid once.
    private static func accountStatus(
        making container: @escaping @Sendable () -> CKContainer
    ) async -> CloudAccountStatus {
        await offMainThread {
            do {
                return CloudAccountStatus(try await container().accountStatus())
            } catch {
                logger.error(
                    """
                    Could not read the iCloud account status: \
                    \(error.localizedDescription, privacy: .public)
                    """
                )
                return .unknown
            }
        }
    }

    /// Runs `work` off the main thread, and waits for it.
    ///
    /// A `Task {}` started from a method of this type inherits its main-actor
    /// isolation, and `lazy` would change when the work runs, not where.
    /// `nonisolated` and `Task.detached` are each enough alone. Both are here
    /// so that no single edit undoes it, and a function of its own gives the
    /// suite something to test.
    nonisolated static func offMainThread<T: Sendable>(
        _ work: @escaping @Sendable () async -> T
    ) async -> T {
        await Task.detached(priority: .utility) { await work() }.value
    }
}
