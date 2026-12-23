//
//  SyncedSettings.swift
//  OpenHikes
//
//  The few preferences that follow the hiker and not the phone, carried by
//  `NSUbiquitousKeyValueStore`. It needs no schema, where the mirrored store
//  would want a permanent CloudKit column for each.
//
//  The list is an allowlist, because what matters is what does not travel:
//
//  - ``SettingsSwitch/backgroundTracking`` is a claim about a permission this
//    device was granted. Synced, it would read on where there is no Always
//    access behind it.
//  - ``SettingsKey/lastSelectedHikeID`` is where this device is in the app, and
//    what a background relaunch matches fixes against: a phone in a drawer
//    would track what the phone in a pocket was looking at.
//  - ``SettingsKey/lastMatchedDistance`` belongs to one device's walk.
//

import Foundation
import os

/// Typed and not `Any`, so that the merge is a pure function over `Equatable`
/// values.
nonisolated enum SyncedSettingValue: Equatable, Sendable {
    case boolean(Bool)
    case text(String)

    /// What either store is handed.
    var stored: Any {
        switch self {
        case .boolean(let flag): flag
        case .text(let text): text
        }
    }
}

/// One key that travels, and what shape its value is.
nonisolated struct SyncedSetting: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case boolean
        case text
    }

    let key: String
    let kind: Kind
    /// Whether this device's `false` outranks iCloud's `true` when the two are
    /// first compared: see ``SyncedSettingsMerge/adopting(local:remote:)``.
    ///
    /// For a switch whose `true` sends something the hiker may have opted out
    /// of. Another device's older `true` must not turn it back on as sync
    /// resumes. The cost is a newer `true` made elsewhere, which the hiker
    /// turns on again here.
    let keepsOptOut: Bool
    /// The key of the setting this one is a part of, for a text setting that
    /// says nothing alone. Where the two stores are first compared and iCloud
    /// has that setting without this one, this one is empty there, and not
    /// missing: what this device has beside its own value is not iCloud's.
    let partOf: String?

    init(key: String, kind: Kind, keepsOptOut: Bool = false, partOf: String? = nil) {
        self.key = key
        self.kind = kind
        self.keepsOptOut = keepsOptOut
        self.partOf = partOf
    }

    /// The allowlist, spelled with the settings' own constants, because a
    /// second copy of a key is a second thing to get wrong.
    static let all: [Self] = [
        Self(key: SettingsKey.tileProviderID, kind: .text),
        Self(key: SettingsKey.keptTileProviderID, kind: .text, partOf: SettingsKey.tileProviderID),
        Self(key: SettingsSwitch.hikingRoutes.key, kind: .boolean),
        Self(key: SettingsSwitch.savePhotosToLibrary.key, kind: .boolean),
        // Its `true` sends a hike's line to Wikimedia: see
        // ``HikeCommonsPhotos``.
        Self(key: SettingsSwitch.commonsPhotos.key, kind: .boolean, keepsOptOut: true),
    ]
}

/// Which way a difference between the two stores is resolved.
nonisolated enum SyncedSettingsMerge {
    /// At startup iCloud wins wherever it has a value. A device that has just
    /// been restored has defaults and not preferences, and preferring those
    /// would reset the hiker's choice here and then in iCloud.
    ///
    /// Except for an opt-out (``SyncedSetting/keepsOptOut``), whose `false` is
    /// kept and sent. A device that has never written the key has no opinion,
    /// and adopts iCloud's.
    static func adopting(
        local: [String: SyncedSettingValue],
        remote: [String: SyncedSettingValue]
    ) -> (pull: [String: SyncedSettingValue], push: [String: SyncedSettingValue]) {
        var pull: [String: SyncedSettingValue] = [:]
        var push: [String: SyncedSettingValue] = [:]
        for setting in SyncedSetting.all {
            let localValue = local[setting.key]
            let remoteValue = remote[setting.key]
            switch (localValue, remoteValue) {
            case (.some(.boolean(false)), .some(.boolean(true))) where setting.keepsOptOut:
                push[setting.key] = .boolean(false)
            case (_, .some(let value)) where localValue != remoteValue:
                pull[setting.key] = value
            case (.some(let value), .none) where setting.partOf.map({ remote[$0] != nil }) == true:
                if value != .text("") { pull[setting.key] = .text("") }
            case (.some(let value), .none):
                push[setting.key] = value
            default:
                continue
            }
        }
        return (pull, push)
    }

    /// After startup, a local change sends only what was edited here: the
    /// values that differ from `baseline`, which is what each key held when the
    /// two stores last agreed.
    ///
    /// Not every value that differs from iCloud's. One that still matches the
    /// baseline is stale, and sending it would undo another device's change
    /// that has not been pulled yet.
    static func pushing(
        local: [String: SyncedSettingValue],
        baseline: [String: SyncedSettingValue]
    ) -> [String: SyncedSettingValue] {
        var push: [String: SyncedSettingValue] = [:]
        for setting in SyncedSetting.all {
            guard let value = local[setting.key], value != baseline[setting.key] else { continue }
            push[setting.key] = value
        }
        return push
    }

    /// After startup, an incoming change to `keys` takes iCloud's value, except
    /// where this device has edited the same key and not yet sent it. That edit
    /// is the later write, so it is sent. Keys outside `keys` are left alone.
    ///
    /// An edit made on the main thread is sent before its `set` returns. One
    /// left unsent was made off it, and its notification is queued behind this
    /// one.
    static func reconciling(
        keys: Set<String>,
        local: [String: SyncedSettingValue],
        remote: [String: SyncedSettingValue],
        baseline: [String: SyncedSettingValue]
    ) -> (pull: [String: SyncedSettingValue], push: [String: SyncedSettingValue]) {
        var pull: [String: SyncedSettingValue] = [:]
        var push: [String: SyncedSettingValue] = [:]
        for setting in SyncedSetting.all where keys.contains(setting.key) {
            let localValue = local[setting.key]
            let remoteValue = remote[setting.key]
            if let value = localValue, value != baseline[setting.key] {
                if value != remoteValue { push[setting.key] = value }
            } else if let value = remoteValue, value != localValue {
                pull[setting.key] = value
            }
        }
        return (pull, push)
    }
}

/// Keeps the allowlisted keys the same on every device signed in to one Apple
/// Account.
@MainActor
final class SyncedSettingsMirror {

    private let defaults: UserDefaults
    private let store: any SyncedSettingsCloudStore
    private let notificationCenter: NotificationCenter
    private var observers: [any NSObjectProtocol] = []
    /// Each synced key's value as the two stores last agreed on it, which is
    /// how the mirror knows which side edited a key: see
    /// ``SyncedSettingsMerge/pushing(local:baseline:)``.
    private var baseline: [String: SyncedSettingValue] = [:]
    /// Raised while ``apply(_:to:)`` writes iCloud's values into `defaults`.
    ///
    /// `UserDefaults.didChangeNotification` is posted inside `set`, and an
    /// observer on `.main` runs at once for a write on the main thread, so
    /// ``defaultsDidChange()`` would run in the middle of a pull. The keys not
    /// yet written would look like edits made here, and the stale values would
    /// go up to iCloud.
    private var isApplying = false

    init(
        defaults: UserDefaults,
        store: any SyncedSettingsCloudStore = NSUbiquitousKeyValueStore.default,
        notificationCenter: NotificationCenter = .default
    ) {
        self.defaults = defaults
        self.store = store
        self.notificationCenter = notificationCenter
    }

    var isRunning: Bool { !observers.isEmpty }

    func start() {
        guard observers.isEmpty else { return }
        observers.append(
            notificationCenter.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                object: store,
                queue: .main
            ) { [weak self] notification in
                let change = SyncedSettingsCloudChange(notification)
                MainActor.assumeIsolated { self?.cloudDidChange(change) }
            }
        )
        observers.append(
            notificationCenter.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: defaults,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.defaultsDidChange() }
            }
        )
        // Flushes the in-memory copy to disk and does not wait on the network.
        // The first read after launch decides whether a restored device adopts
        // the hiker's choices or overwrites them.
        store.synchronize()
        adopt()
    }

    func stop() {
        for observer in observers {
            notificationCenter.removeObserver(observer)
        }
        observers = []
    }

    // MARK: - Directions

    /// Remote first, over the whole allowlist: see
    /// ``SyncedSettingsMerge/adopting(local:remote:)``.
    private func adopt() {
        let plan = SyncedSettingsMerge.adopting(local: localValues(), remote: remoteValues())
        apply(plan.pull, to: defaults)
        write(plan.push, to: store)
        baseline = localValues()
    }

    /// iCloud's store said something changed.
    ///
    /// A new account, or the first download after joining one, is the restored
    /// device again and adopts remote first. The store discards what was
    /// written here before that download, so an edit made in that window gives
    /// way to iCloud's value. Anything else is confined to the keys the
    /// notification names, so that pulling one setting cannot overwrite a
    /// pending edit to another.
    func cloudDidChange(_ change: SyncedSettingsCloudChange) {
        switch change.reason {
        case .initialSync, .accountChange:
            adopt()
        case .server, .quotaViolation:
            let plan = SyncedSettingsMerge.reconciling(
                keys: change.keys,
                local: localValues(),
                remote: remoteValues(),
                baseline: baseline
            )
            apply(plan.pull, to: defaults)
            write(plan.push, to: store)
            let local = localValues()
            for setting in SyncedSetting.all where change.keys.contains(setting.key) {
                baseline[setting.key] = local[setting.key]
            }
        }
    }

    /// Something in the defaults suite changed, synced or not.
    func defaultsDidChange() {
        guard !isApplying else { return }
        let local = localValues()
        write(SyncedSettingsMerge.pushing(local: local, baseline: baseline), to: store)
        baseline = local
    }

    // MARK: - Reading and writing

    private func localValues() -> [String: SyncedSettingValue] {
        var values: [String: SyncedSettingValue] = [:]
        for setting in SyncedSetting.all {
            // `object(forKey:)`, because the typed accessors cannot tell
            // `false` from never set, which decides whether this device has an
            // opinion to push.
            //
            // The value itself is read typed: a launch argument is a string,
            // and `bool(forKey:)` reads its "YES" where a cast would not.
            guard defaults.object(forKey: setting.key) != nil else { continue }
            switch setting.kind {
            case .boolean:
                values[setting.key] = .boolean(defaults.bool(forKey: setting.key))
            case .text:
                guard let text = defaults.string(forKey: setting.key) else { continue }
                values[setting.key] = .text(text)
            }
        }
        return values
    }

    private func remoteValues() -> [String: SyncedSettingValue] {
        var values: [String: SyncedSettingValue] = [:]
        for setting in SyncedSetting.all {
            let object = store.object(forKey: setting.key)
            switch setting.kind {
            case .boolean:
                guard let flag = object as? Bool else { continue }
                values[setting.key] = .boolean(flag)
            case .text:
                guard let text = object as? String else { continue }
                values[setting.key] = .text(text)
            }
        }
        return values
    }

    /// Writes only what differs, because `UserDefaults` posts its change
    /// notification for every `set`, equal value or not.
    private func apply(
        _ values: [String: SyncedSettingValue],
        to defaults: UserDefaults
    ) {
        let current = localValues()
        isApplying = true
        defer { isApplying = false }
        for (key, value) in values where current[key] != value {
            defaults.set(value.stored, forKey: key)
        }
    }

    private func write(
        _ values: [String: SyncedSettingValue],
        to store: any SyncedSettingsCloudStore
    ) {
        let current = remoteValues()
        for (key, value) in values where current[key] != value {
            store.set(value.stored, forKey: key)
        }
    }
}
