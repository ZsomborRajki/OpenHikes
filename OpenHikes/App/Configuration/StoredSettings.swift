//
//  StoredSettings.swift
//  OpenHikes
//
//  The settings the always-on screens draw from, as values that change when
//  the settings do and at no other time.
//

import Foundation
import Observation
import OpenHikesData

/// The map's style and hiking-route layer, the hikes list's order, the
/// photo-library switch and the auto-save one, read from `UserDefaults` and
/// published only when they change.
///
/// `@AppStorage` cannot be handed to a screen that is always up. It re-runs the
/// view that declares it on **every** write to its `UserDefaults` — any key,
/// from anywhere in the app, whatever the value — which
/// `AppStorageInvalidationTests` pins, and this app writes there all the time:
/// the selected hike on every selection, the weather reading, the
/// entitlement, and a followed trail's last matched distance each time its
/// position is published.
/// The map screen's root, the hikes list and the hike detail screen each held
/// one, so every one of those writes was a pass of all three. Here the suite's
/// change notification re-reads each value, and Observation publishes only the
/// ones that moved, so a screen reading one re-runs when that setting changes and not
/// when something else is written beside it.
///
/// Who writes these is unchanged. *Map Modes* and the settings screen keep
/// their `@AppStorage` bindings — a screen that is only up while it is being
/// used can afford them — and their writes reach this through the
/// notification, as iCloud's copy does through ``SyncedSettingsMirror``. Two
/// are written here: the list's order, by the list's own menu, and the map,
/// by the row on *Offline Maps* that goes back to the one its downloads are
/// for.
@Observable
final class StoredSettings {
    /// The chosen map — see ``TileProvider/renderable(id:entitlement:)`` for
    /// the one actually drawn.
    private(set) var tileProviderID = TileProvider.default.id
    /// Whether OpenStreetMap's hiking routes are drawn over it.
    private(set) var showsHikingRoutes = SettingsSwitch.hikingRoutes.initial
    /// The hikes list's order, as ``HikeListSort``'s raw value.
    private(set) var hikeListSort = HikeListSort.newest.rawValue
    /// Whether a photo filed by the app is also saved to the photo library.
    /// Only ever read when one is filed, so no screen depends on it.
    private(set) var savesPhotosToLibrary = SettingsSwitch.savePhotosToLibrary.initial
    /// Whether the map around the selected hike is kept as it is browsed —
    /// see ``SettingsSwitch/autoSaveTiles``. Read by the hike screen's
    /// note about its saved map, and by nothing above it.
    private(set) var autoSavesTiles = SettingsSwitch.autoSaveTiles.initial
    /// Whether a hike with no photographs is given Wikimedia Commons' the
    /// first time it is opened — see ``SettingsSwitch/commonsPhotos``.
    /// Read by the hike's photo section, and by nothing above it.
    private(set) var addsCommonsPhotos = SettingsSwitch.commonsPhotos.initial

    @ObservationIgnored private let defaults: UserDefaults
    /// Holds the suite's change notification, and takes it down with this —
    /// the app-hosted test bundles build a model, and so one of these, per
    /// suite.
    @ObservationIgnored private let preferenceObservation = PreferenceObservation()

    init(defaults: UserDefaults) {
        self.defaults = defaults
        refresh()
        // Scoped to this suite, never the process-wide notification. A write
        // made on the main thread is delivered before it returns, so an
        // `@AppStorage` binding on *Map Modes* and the screens reading this move
        // in the same update.
        preferenceObservation.observe(defaults: defaults) { [weak self] in
            self?.refresh()
        }
    }

    /// Chooses another map, as a card on *Map Modes* does.
    func setTileProviderID(_ id: String) {
        guard id != tileProviderID else { return }
        tileProviderID = id
        defaults.set(id, forKey: SettingsKey.tileProviderID)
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
        tileProviderID = defaults.string(forKey: SettingsKey.tileProviderID) ?? TileProvider.default.id
        showsHikingRoutes = defaults.isOn(.hikingRoutes)
        hikeListSort = defaults.string(forKey: SettingsKey.hikeListSort) ?? HikeListSort.newest.rawValue
        savesPhotosToLibrary = defaults.isOn(.savePhotosToLibrary)
        autoSavesTiles = defaults.isOn(.autoSaveTiles)
        addsCommonsPhotos = defaults.isOn(.commonsPhotos)
    }
}
