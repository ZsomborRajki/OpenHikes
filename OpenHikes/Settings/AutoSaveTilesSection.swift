//
//  AutoSaveTilesSection.swift
//  OpenHikes
//
//  The settings switch over keeping the map around a hike as it is browsed:
//  see ``SettingsSwitch/autoSaveTiles``. The footer sends a hiker on the
//  OpenHikes map to *Offline Maps*.
//
//  A view rather than a computed property on ``StorageSettings``, so that the
//  `@AppStorage` behind it is this section's input and not the whole page's.
//

import SwiftUI

struct AutoSaveTilesSection: View {
    /// Told when the switch moves, so that the selected hike starts or stops
    /// being saved for at once: see ``AutoSaveController/switchDidChange()``.
    let autoSave: AutoSaveController

    @AppStorage(.autoSaveTiles) private var isOn: Bool

    var body: some View {
        Section {
            Toggle("Auto-Save Tiles", isOn: $isOn)
                .accessibilityIdentifier("auto-save-tiles-toggle")
                // After the write, which the controller reads back from the
                // same defaults.
                .onChange(of: isOn) { _, _ in autoSave.switchDidChange() }
        } footer: {
            Text("""
            Saves the map around a hike as you browse it, so it’s there without a signal. For the \
            OpenHikes map, Offline Maps downloads a whole country instead.
            """)
        }
    }
}
