//
//  OfflineCountriesSettingsRow.swift
//  OpenHikes
//
//  *Offline Maps* in Settings: what the downloaded countries take, and the
//  same list *Map Modes* opens over the map, here without one. It is on the
//  menu, where a Mac finds it too, and again on the storage page, as the
//  first of the amounts there, where somebody freeing space looks.
//
//  Reads the countries from the app's model in the environment rather than
//  being handed them, so neither screen takes a new input; a preview, which
//  has no model, draws nothing.
//

import CoreLocation
import SwiftUI

struct OfflineCountriesSettingsRow: View {
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    /// The color of the row's segment on the storage page's bar, where the
    /// row wears a dot as the amounts beside it do. `nil` on the menu, where
    /// it wears its symbol.
    var marker: Color?

    var body: some View {
        if let appModel {
            let countries = appModel.offlineCountries
            NavigationLink {
                SettingsOfflineCountries(countries: countries, locationManager: appModel.locationManager)
            } label: {
                HStack {
                    Label {
                        Text("Offline Maps")
                    } icon: {
                        if let marker {
                            StorageMarker(color: marker)
                        } else {
                            Image(systemName: MapModesOfflineMapsRow.symbolName)
                        }
                    }
                    Spacer()
                    Text(OfflineCountryRow.bytes(countries.installedByteCount))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier(marker == nil ? "settings-offline-maps" : "storage-offline-maps")
        }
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
