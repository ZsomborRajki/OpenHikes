//
//  SyncedSettingsMergeTests.swift
//  OpenHikesTests
//
//  "Last writer wins" has one awkward case, and it is the case that matters
//  most: a phone taken out of its box has defaults, not preferences.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Synced settings merge")
struct SyncedSettingsMergeTests {
    private enum Constants {
        static let terrain = "osm_terrain"
        static let osm = "openstreetmap"
    }

    /// The restored-device case. Local is a default the app chose; remote is a
    /// choice the person made. Preferring local would quietly reset it — and
    /// then push the reset back up to every other device.
    @Test("iCloud's value wins where the two disagree")
    func remoteWinsOnDisagreement() {
        let result = SyncedSettingsMerge.adopting(
            local: [SettingsKey.tileProviderID: .text(Constants.osm)],
            remote: [SettingsKey.tileProviderID: .text(Constants.terrain)]
        )

        #expect(result.pull[SettingsKey.tileProviderID] == .text(Constants.terrain))
        #expect(result.push.isEmpty)
    }

    /// The first-device case: nothing is up there yet, so this device's
    /// settings are the only opinion in existence.
    @Test("A local value iCloud has never seen is pushed")
    func localValueIsPushedWhenRemoteIsEmpty() {
        let result = SyncedSettingsMerge.adopting(
            local: [
                SettingsKey.tileProviderID: .text(Constants.terrain),
                SettingsSwitch.savePhotosToLibrary.key: .boolean(true),
            ],
            remote: [:]
        )

        #expect(result.pull.isEmpty)
        #expect(result.push[SettingsKey.tileProviderID] == .text(Constants.terrain))
        #expect(result.push[SettingsSwitch.savePhotosToLibrary.key] == .boolean(true))
    }

    /// The steady state, which is almost every launch: nothing to say in
    /// either direction, and so nothing written to either store.
    @Test("Agreement moves nothing")
    func agreementIsSilent() {
        let both: [String: SyncedSettingValue] = [
            SettingsKey.tileProviderID: .text(Constants.terrain),
            SettingsSwitch.savePhotosToLibrary.key: .boolean(false),
        ]

        let result = SyncedSettingsMerge.adopting(local: both, remote: both)

        #expect(result.pull.isEmpty)
        #expect(result.push.isEmpty)
    }

    @Test("A key neither store has stays absent")
    func absentKeysStayAbsent() {
        let result = SyncedSettingsMerge.adopting(local: [:], remote: [:])

        #expect(result.pull.isEmpty)
        #expect(result.push.isEmpty)
    }

    /// The allowlist is the feature. A key that describes *this* device — a
    /// granted location permission, where this phone is in the app — must not
    /// be able to travel just because someone added it to `SettingsKey`.
    @Test("Only the allowlisted keys are considered")
    func nonAllowlistedKeysAreIgnored() {
        let result = SyncedSettingsMerge.adopting(
            local: [SettingsSwitch.backgroundTracking.key: .boolean(true)],
            remote: [SettingsKey.lastSelectedHikeID: .text(UUID().uuidString)]
        )

        #expect(result.pull.isEmpty)
        #expect(result.push.isEmpty)
    }

    /// After startup a local value that still matches the baseline is stale,
    /// not chosen, however much it differs from iCloud's.
    @Test("Only values edited since the stores last agreed are pushed")
    func pushSendsOnlyEdits() {
        let push = SyncedSettingsMerge.pushing(
            local: [
                SettingsKey.tileProviderID: .text(Constants.osm),
                SettingsSwitch.savePhotosToLibrary.key: .boolean(true),
            ],
            baseline: [
                SettingsKey.tileProviderID: .text(Constants.osm),
                SettingsSwitch.savePhotosToLibrary.key: .boolean(false),
            ]
        )

        #expect(push == [SettingsSwitch.savePhotosToLibrary.key: .boolean(true)])
    }

    /// An incoming change is taken key by key: a key it does not name stays,
    /// and a key edited here and not yet sent is sent rather than overwritten.
    @Test("An incoming change pulls its own keys and keeps unsent local edits")
    func reconcileRespectsKeysAndPendingEdits() {
        let baseline: [String: SyncedSettingValue] = [
            SettingsKey.tileProviderID: .text(Constants.osm),
            SettingsSwitch.hikingRoutes.key: .boolean(false),
            SettingsSwitch.savePhotosToLibrary.key: .boolean(false),
        ]
        let result = SyncedSettingsMerge.reconciling(
            keys: [SettingsKey.tileProviderID, SettingsSwitch.savePhotosToLibrary.key],
            local: [
                SettingsKey.tileProviderID: .text(Constants.osm),
                SettingsSwitch.hikingRoutes.key: .boolean(false),
                SettingsSwitch.savePhotosToLibrary.key: .boolean(true),
            ],
            remote: [
                SettingsKey.tileProviderID: .text(Constants.terrain),
                SettingsSwitch.hikingRoutes.key: .boolean(true),
                SettingsSwitch.savePhotosToLibrary.key: .boolean(false),
            ],
            baseline: baseline
        )

        #expect(result.pull == [SettingsKey.tileProviderID: .text(Constants.terrain)])
        #expect(result.push == [SettingsSwitch.savePhotosToLibrary.key: .boolean(true)])
    }

    @Test("At adoption, an opt-out held here outranks iCloud's true; no opinion here adopts it")
    func optOutOutranksRemoteAtAdoption() {
        let key = SettingsSwitch.commonsPhotos.key
        #expect(SyncedSetting.all.contains { $0.key == key && $0.keepsOptOut })

        let held = SyncedSettingsMerge.adopting(local: [key: .boolean(false)], remote: [key: .boolean(true)])
        let none = SyncedSettingsMerge.adopting(local: [:], remote: [key: .boolean(true)])
        let backOn = SyncedSettingsMerge.adopting(local: [key: .boolean(true)], remote: [key: .boolean(false)])

        #expect(held.pull.isEmpty)
        #expect(held.push == [key: .boolean(false)])
        #expect(none.pull == [key: .boolean(true)])
        #expect(backOn.pull == [key: .boolean(false)], "an opt-out made elsewhere is adopted as before")
    }

    /// A map picked in the phone's other appearance is named beside the map.
    /// iCloud's map without that name follows the phone (``MapChoice``), and
    /// has to go on doing so.
    @Test("At adoption, iCloud's map comes without what this device kept beside its own")
    func keptMapIsAdoptedWithItsMap() {
        let map = SettingsKey.tileProviderID
        let kept = SettingsKey.keptTileProviderID
        let pinnedHere: [String: SyncedSettingValue] = [map: .text("osm"), kept: .text("osm")]

        let follows = SyncedSettingsMerge.adopting(local: pinnedHere, remote: [map: .text("osm")])
        #expect(follows.pull == [kept: .text("")])
        #expect(follows.push.isEmpty)

        let empty = SyncedSettingsMerge.adopting(local: pinnedHere, remote: [:])
        #expect(empty.pull.isEmpty)
        #expect(empty.push == pinnedHere, "with no map in iCloud, this device's choice is the only one")

        let settled = SyncedSettingsMerge.adopting(
            local: [map: .text("osm"), kept: .text("")],
            remote: [map: .text("osm")]
        )
        #expect(settled.pull.isEmpty && settled.push.isEmpty)

        let pinnedThere = SyncedSettingsMerge.adopting(local: [map: .text("osm")], remote: pinnedHere)
        #expect(pinnedThere.pull == [kept: .text("osm")])
    }

    @Test("The allowlist holds exactly the device-independent preferences")
    func allowlistContents() {
        let keys = Set(SyncedSetting.all.map(\.key))

        #expect(keys == [
            SettingsKey.tileProviderID,
            SettingsKey.keptTileProviderID,
            SettingsSwitch.hikingRoutes.key,
            SettingsSwitch.savePhotosToLibrary.key,
            SettingsSwitch.commonsPhotos.key,
        ])
        #expect(!keys.contains(SettingsSwitch.backgroundTracking.key))
        #expect(!keys.contains(SettingsKey.lastSelectedHikeID))
        #expect(!keys.contains(SettingsKey.lastMatchedDistance))
    }
}
