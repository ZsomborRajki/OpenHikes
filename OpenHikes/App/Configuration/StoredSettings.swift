//
//  StoredSettings.swift
//  OpenHikes
//

import Foundation
import Observation
import OpenHikesData

/// The settings the always-on screens draw from, read from `UserDefaults` and
/// published only when they change.
///
/// `@AppStorage` re-runs the view that declares it on **every** write to its
/// `UserDefaults`, whatever the key, which `AppStorageInvalidationTests` pins,
/// and this app writes there all the time. Here the suite's change
/// notification re-reads each value, and Observation publishes only the ones
/// that moved.
///
/// A screen that is only up while it is being used can keep its `@AppStorage`,
/// and its writes reach this through the notification.
@Observable
final class StoredSettings {
    /// The map drawn: the chosen one, light or dark as the phone is. See
    /// ``MapChoice``.
    private(set) var tileProviderID = TileProvider.default.id
    /// Whether OpenStreetMap's hiking routes are drawn over it.
    private(set) var showsHikingRoutes = SettingsSwitch.hikingRoutes.initial
    /// The hikes list's order, as ``HikeListSort``'s raw value.
    private(set) var hikeListSort = HikeListSort.newest.rawValue
    /// Whether a photo filed by the app is also saved to the photo library.
    private(set) var savesPhotosToLibrary = SettingsSwitch.savePhotosToLibrary.initial
    /// See ``SettingsSwitch/autoSaveTiles``.
    private(set) var autoSavesTiles = SettingsSwitch.autoSaveTiles.initial
    /// See ``SettingsSwitch/commonsPhotos``.
    private(set) var addsCommonsPhotos = SettingsSwitch.commonsPhotos.initial
    /// See ``SettingsSwitch/keepScreenAwake``.
    private(set) var keepsScreenAwake = SettingsSwitch.keepScreenAwake.initial

    /// Whether the phone is in its dark appearance, as
    /// ``PhoneAppearanceReader`` last reported it.
    @ObservationIgnored private var isPhoneDark = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let preferenceObservation = PreferenceObservation()

    init(defaults: UserDefaults) {
        self.defaults = defaults
        refresh()
        // Scoped to this suite, never the process-wide notification. A write
        // made on the main thread is delivered before it returns, so an
        // `@AppStorage` binding and the screens reading this move in the same
        // update.
        preferenceObservation.observe(defaults: defaults) { [weak self] in
            self?.refresh()
        }
    }

    /// Chooses `provider`, as its card on *Map Modes* does.
    func chooseMap(_ provider: TileProvider) {
        MapChoice(picking: provider, onDarkPhone: isPhoneDark).store(in: defaults)
        readMap()
    }

    /// Chooses the OpenHikes map, light or dark as the phone is.
    func chooseOpenHikesMap() {
        chooseMap(TileProvider.openStreetMap.drawn(onDarkPhone: isPhoneDark))
    }

    func setHikingRoutes(_ isOn: Bool) {
        guard isOn != showsHikingRoutes else { return }
        defaults.set(isOn, forKey: SettingsSwitch.hikingRoutes.key)
    }

    /// The phone turned dark or light, or the first window has said which it
    /// is.
    func phoneAppearanceDidChange(isDark: Bool) {
        isPhoneDark = isDark
        readMap()
    }

    /// Puts the hikes list in another order, and remembers it.
    func setHikeListSort(_ rawValue: String) {
        guard rawValue != hikeListSort else { return }
        hikeListSort = rawValue
        defaults.set(rawValue, forKey: SettingsKey.hikeListSort)
    }

    /// Re-reads every value, on every write the app makes to the suite,
    /// because the notification names no key. The values that did not move wake
    /// no reader: `@Observable` drops an equal write to an `Equatable` property.
    private func refresh() {
        readMap()
        showsHikingRoutes = defaults.isOn(.hikingRoutes)
        hikeListSort = defaults.string(forKey: SettingsKey.hikeListSort) ?? HikeListSort.newest.rawValue
        savesPhotosToLibrary = defaults.isOn(.savePhotosToLibrary)
        autoSavesTiles = defaults.isOn(.autoSaveTiles)
        addsCommonsPhotos = defaults.isOn(.commonsPhotos)
        keepsScreenAwake = defaults.isOn(.keepScreenAwake)
    }

    private func readMap() {
        tileProviderID = MapChoice(in: defaults).provider(onDarkPhone: isPhoneDark).id
    }
}
