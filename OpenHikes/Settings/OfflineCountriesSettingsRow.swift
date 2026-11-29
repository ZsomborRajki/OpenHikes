//
//  OfflineCountriesSettingsRow.swift
//  OpenHikes
//
//  *Offline Maps* in Settings: what the downloaded countries take, and the
//  same list *Map Modes* opens over the map, here without one. It is on the
//  menu, where a Mac finds it too, and again on the storage page, as the
//  first of the amounts there, where somebody freeing space looks.
//
//  **What they take is measured, never read off the index.** The index says
//  what each file should be, and it keeps an area whose basemap has gone or
//  was cut short so that the area can be repaired. Added up, it would put a
//  whole archive that is not on the device into what the app is said to
//  take. See ``OfflineCountries/storedByteCount()``. It is measured again
//  whenever the files change (``OfflineCountries/storedRevision``), and a
//  measurement overtaken by a later one is never shown.
//
//  Both rows read the countries from the app's model in the environment
//  rather than being handed them, so neither screen takes a new input; a
//  preview, which has no model, draws nothing.
//

import CoreLocation
import SwiftUI

/// *Offline Maps* on the settings menu, with what the countries take.
struct OfflineCountriesSettingsRow: View {
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    /// `nil` until measured, and where a file's size cannot be read. The row
    /// then shows no amount: a menu is no place for a placeholder, and the
    /// storage page is where the amounts are accounted for.
    @State private var storedBytes: Int64?

    var body: some View {
        if let appModel {
            let countries = appModel.offlineCountries
            NavigationLink {
                SettingsOfflineCountries(countries: countries, locationManager: appModel.locationManager)
            } label: {
                OfflineMapsRowLabel(bytes: storedBytes, placeholder: nil) {
                    Image(systemName: MapModesOfflineMapsRow.symbolName)
                }
            }
            .accessibilityIdentifier("settings-offline-maps")
            // Again whenever the areas' files change, a repair under the
            // open menu included, and each time the menu comes back.
            .task(id: countries.storedRevision) {
                await countries.measureStoredBytes { storedBytes = $0 }
            }
        }
    }
}

/// *Offline Maps* on the storage page: the first of the four amounts, with
/// the dot of its segment and the figure the page measured for its total, so
/// that the row and the total cannot disagree.
struct OfflineCountriesStorageRow: View {
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    /// The color of the row's segment on the bar.
    let marker: Color
    /// `nil` until measured, and where it cannot be.
    let bytes: Int64?

    var body: some View {
        if let appModel {
            NavigationLink {
                SettingsOfflineCountries(
                    countries: appModel.offlineCountries,
                    locationManager: appModel.locationManager
                )
            } label: {
                OfflineMapsRowLabel(bytes: bytes, placeholder: "…") {
                    StorageMarker(color: marker)
                }
            }
            .accessibilityIdentifier("storage-offline-maps")
        }
    }
}

/// The name and the amount, as one element that reads as both.
private struct OfflineMapsRowLabel<Icon: View>: View {
    let bytes: Int64?
    /// What stands for an amount not known yet, or `nil` to show none.
    let placeholder: String?
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack {
            Label {
                Text("Offline Maps")
            } icon: {
                icon
            }
            Spacer()
            if let amount = bytes.map(OfflineCountryRow.bytes) ?? placeholder {
                Text(amount)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Offline Maps")
        .accessibilityValue(spokenAmount)
    }

    /// "…" is a placeholder a screen reader has no way to interpret, so the
    /// row that shows it says what it stands for.
    private var spokenAmount: String {
        if let bytes { return OfflineCountryRow.bytes(bytes) }
        return placeholder == nil ? "" : String(localized: "Measuring")
    }
}

/// The list, pushed in Settings. The hiker's position is read once, as it
/// comes up, so a fix neither re-runs the row above nor reorders the list.
private struct SettingsOfflineCountries: View {
    let countries: OfflineCountries
    let locationManager: LocationManager

    @State private var near: CLLocationCoordinate2D?
    @State private var list = OfflineCountriesListState()

    private static let ground: Color = {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemGroupedBackground)
        #endif
    }()

    var body: some View {
        OfflineCountriesList(countries: countries, state: list, near: near)
            // The list's own ground, under the bar that stands over it too:
            // in the map's sheet both are on its glass, and here there is
            // none.
            .background(Self.ground)
            .navigationTitle("Offline Maps")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear { near = locationManager.coordinate }
            .task { await countries.refreshList() }
    }
}
