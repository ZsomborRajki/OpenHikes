//
//  MapModesOfflineMapsRow.swift
//  OpenHikes
//
//  *Offline Maps* on *Map Modes*: what is downloaded for the OpenHikes map,
//  and the way to the list. Its first-run tip is the only one *Map Modes*
//  shows, because a row at the foot of a sheet about choosing a map is easy to
//  pass.
//

import SwiftUI
import TipKit

struct MapModesOfflineMapsRow: View {
    /// `nonisolated` because the first-run tip draws it too
    /// (``OfflineMapsTip``), and a tip is not main-actor isolated.
    nonisolated static let symbolName = "arrow.down.circle"

    let countries: OfflineCountries
    let onOpen: () -> Void

    @Environment(\.appTips) private var tips

    private static let horizontalMargin: CGFloat = 16

    var body: some View {
        VStack(spacing: 8) {
            if tips != nil {
                TipView(OfflineMapsTip())
            }
            Button {
                tips?.used(OfflineMapsTip())
                onOpen()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: Self.symbolName)
                        .font(.title2)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Offline Maps")
                            .foregroundStyle(.primary)
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(12)
                .glassSurface(.regular.interactive(), in: .rect(cornerRadius: 12))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("map-modes-offline-maps")
        }
        .padding(.horizontal, Self.horizontalMargin)
        .padding(.bottom, 12)
    }

    /// The countries downloaded and what they take, or what the row is for.
    private var summary: String {
        let names = Self.names(of: countries.installed.values.map(\.country))
        guard !names.isEmpty else {
            return String(localized: "Download a country to use the OpenHikes map with no signal.")
        }
        let size = countries.installedByteCount.fileSizeText
        return String(localized: "\(names.formatted(.list(type: .and))) · \(size)")
    }

    /// What `countries` are called, in the order *Offline Maps* lists them.
    static func names(
        of countries: [OfflineCountryManifest.Country],
        language: String = VectorTileLabels.appLocalization
    ) -> [String] {
        OfflineCountries.sortedByName(countries, language: language)
            .map { OfflineCountries.name(of: $0, language: language) }
    }
}
