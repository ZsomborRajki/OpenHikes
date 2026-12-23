//
//  OfflineCountriesHead.swift
//  OpenHikes
//
//  The head of *Offline Maps*' list, over every area: which map the downloads
//  are for, the way back to it where another is selected, *Extra Detail* and
//  *Elevation Data*.
//
//  The heading always says which map, because nothing else on the screen does:
//  the outlines are drawn over whichever map is up, and a hiker on Apple Maps
//  who downloads a country still has no map with no signal.
//
//  The switches are over the list because they change what every download below
//  them costs, and each is a section so that it has its own footer.
//

import SwiftUI

struct OfflineCountriesHead: View {
    let countries: OfflineCountries

    var body: some View {
        Section {
            OfflineCountriesMapRow()
            Toggle("Extra Detail", isOn: Binding(
                get: { countries.includesDetail },
                set: { countries.setIncludesDetail($0) }
            ))
            .accessibilityIdentifier("offline-maps-extra-detail")
        } header: {
            // A sentence, so not in a heading's weight, case or grey.
            Text("Downloads are for the OpenHikes map only.")
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                .textCase(nil)
        } footer: {
            Text(
                """
                Adds buildings and small places such as water taps, toilets and benches. \
                Downloads take about twice the space.
                """
            )
        }
        Section {
            Toggle("Elevation Data", isOn: Binding(
                get: { countries.includesElevation },
                set: { countries.setIncludesElevation($0) }
            ))
            .accessibilityIdentifier("offline-maps-elevation-data")
        } footer: {
            Text(
                """
                Gives trails in a downloaded country their elevation profile with no signal. \
                Large or icy countries take much more space.
                """
            )
        }
    }
}

/// The row that says another map is selected, and selects the OpenHikes one:
/// drawn only while the downloads are not drawn on the map on screen
/// (``OfflineCountries/areDrawn(on:)``).
///
/// Reads the selected map from the environment, so the list takes no new input
/// and a pass of this row is no pass of the list.
struct OfflineCountriesMapRow: View {
    @Environment(OpenHikesModel.self) private var appModel: OpenHikesModel?

    var body: some View {
        if let appModel {
            let selected = TileProvider.renderable(
                id: appModel.storedSettings.tileProviderID,
                entitlement: appModel.entitlement.state
            )
            if !OfflineCountries.areDrawn(on: selected) {
                Button {
                    appModel.storedSettings.setTileProviderID(TileProvider.openStreetMap.id)
                } label: {
                    label(selected: selected)
                }
                .accessibilityIdentifier("offline-maps-use-openhikes-map")
            }
        }
    }

    private func label(selected: TileProvider) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // A hierarchical style in a button's label is a level of its
                // tint.
                Text("You’re using \(selected.name).")
                    .foregroundStyle(Color.primary)
                Text("Use the OpenHikes Map")
                    .font(.footnote)
                    .foregroundStyle(.tint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
