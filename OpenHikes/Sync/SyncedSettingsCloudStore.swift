//
//  SyncedSettingsCloudStore.swift
//  OpenHikes
//
//  The slice of iCloud's key-value store ``SyncedSettingsMirror`` uses, and
//  what one of its change notifications says. The real store is real iCloud
//  even in a test host, and notifies when the system decides, so a suite stands
//  in for it to stage the orders that lose a preference.
//

import Foundation

protocol SyncedSettingsCloudStore: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: SyncedSettingsCloudStore {}

/// What one `didChangeExternallyNotification` reports, reduced to a `Sendable`
/// value inside the notification's closure.
nonisolated struct SyncedSettingsCloudChange: Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        /// Another device wrote, and the server passed it on.
        case server
        /// The first download since this device joined the account. Any write
        /// made here before it was discarded.
        case initialSync
        /// This device's own writes went over the store's quota.
        case quotaViolation
        /// A different Apple Account's store has replaced this one.
        case accountChange
    }

    /// What a notification that does not name its keys is taken to mean.
    static let allKeys = Set(SyncedSetting.all.map(\.key))

    let reason: Reason
    let keys: Set<String>

    init(reason: Reason, keys: Set<String> = allKeys) {
        self.reason = reason
        self.keys = keys
    }

    /// A reason the store does not send today reads as `.server`, so that it is
    /// reconciled key by key and cannot overwrite a local choice wholesale.
    init(_ notification: Notification) {
        let userInfo = notification.userInfo ?? [:]
        switch userInfo[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int {
        case NSUbiquitousKeyValueStoreInitialSyncChange: reason = .initialSync
        case NSUbiquitousKeyValueStoreQuotaViolationChange: reason = .quotaViolation
        case NSUbiquitousKeyValueStoreAccountChange: reason = .accountChange
        default: reason = .server
        }
        keys = (userInfo[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]).map(Set.init) ?? Self.allKeys
    }
}
