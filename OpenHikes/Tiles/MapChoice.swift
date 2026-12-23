//
//  MapChoice.swift
//  OpenHikes
//
//  Which map the hiker chose, and which one that draws with the phone light or
//  dark.
//
//  What is stored is the choice as it was made, never the map drawn. It travels
//  through iCloud (``SyncedSetting``), so a phone that rewrote it as it turned
//  dark would turn a light iPad's map dark, which would write it back.
//

import Foundation

/// The hiker's choice of map. It follows the phone's appearance, unless the map
/// was picked in the phone's other one.
nonisolated struct MapChoice: Equatable, Sendable {
    /// The id of the chosen map, or `nil` until one is chosen, which reads as
    /// the default.
    let providerID: String?
    /// The id of a map picked in the phone's other appearance, such as a dark
    /// map on a light phone. It was meant, so it is drawn as it is in both.
    ///
    /// An id and not a flag, because the map can change without it: an older
    /// build on another device writes ``providerID`` alone. The choice then
    /// follows the phone again.
    let keptProviderID: String?

    init(providerID: String?, keptProviderID: String? = nil) {
        self.providerID = providerID
        self.keptProviderID = keptProviderID
    }

    /// The choice a tap on `provider`'s card makes.
    init(picking provider: TileProvider, onDarkPhone isPhoneDark: Bool) {
        let suitsPhone = provider.drawn(onDarkPhone: isPhoneDark) == provider
        self.init(providerID: provider.id, keptProviderID: suitsPhone ? nil : provider.id)
    }

    /// The map this draws.
    func provider(onDarkPhone isPhoneDark: Bool) -> TileProvider {
        let chosen = TileProvider.provider(id: providerID)
        // The stored ids, and not `chosen`: a map the app no longer has is
        // drawn as the default, which nobody kept.
        if let keptProviderID, keptProviderID == providerID { return chosen }
        return chosen.drawn(onDarkPhone: isPhoneDark)
    }
}

nonisolated extension MapChoice {
    init(in defaults: UserDefaults) {
        self.init(
            providerID: defaults.string(forKey: SettingsKey.tileProviderID),
            keptProviderID: defaults.string(forKey: SettingsKey.keptTileProviderID)
        )
    }

    /// Writes the choice. A kept map is cleared with an empty string, because
    /// ``SyncedSettingsMirror`` sends values and never a removal.
    func store(in defaults: UserDefaults) {
        let kept = keptProviderID ?? ""
        if kept != defaults.string(forKey: SettingsKey.keptTileProviderID) ?? "" {
            defaults.set(kept, forKey: SettingsKey.keptTileProviderID)
        }
        defaults.set(providerID, forKey: SettingsKey.tileProviderID)
    }
}
