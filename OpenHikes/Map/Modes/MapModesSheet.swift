//
//  MapModesSheet.swift
//  OpenHikes
//
//  *Map Modes*: a card for every map, the *Hiking Routes* choice, the way to
//  *Offline Maps*, and the credits along the bottom. Only as tall as what it
//  holds, so the map above it is in view as a card changes it.
//

import SwiftUI

extension View {
    /// Attached to the sheet's contents or a place card: see ``MapControlModals``.
    func mapModesSheet(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter,
        settings: StoredSettings,
        locationManager: LocationManager,
        offlineCountries: OfflineCountries
    ) -> some View {
        modifier(
            MapModesSheetModifier(
                modals: modals,
                presenter: presenter,
                settings: settings,
                locationManager: locationManager,
                offlineCountries: offlineCountries
            )
        )
    }
}

private struct MapModesSheetModifier: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter
    let settings: StoredSettings
    let locationManager: LocationManager
    let offlineCountries: OfflineCountries

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: modals.binding(Bindable(modals).showsMapModes, for: presenter),
            onDismiss: modals.mapModesDidDismiss
        ) {
            MapModesView(
                settings: settings,
                locationManager: locationManager,
                offlineCountries: offlineCountries,
                onClose: { modals.showsMapModes = false },
                onOpenOfflineMaps: modals.dismissMapModesOpeningOfflineMaps
            )
        }
    }
}

struct MapModesView: View {
    let settings: StoredSettings
    let locationManager: LocationManager
    let offlineCountries: OfflineCountries
    let onClose: () -> Void
    let onOpenOfflineMaps: () -> Void

    /// How tall the contents stand, and so the sheet.
    @State private var contentHeight = Self.estimatedHeight

    /// For the one pass before the contents have been measured.
    private static let estimatedHeight: CGFloat = 320
    private static let horizontalMargin: CGFloat = 16
    private static let topPadding: CGFloat = 14
    private static let bottomPadding: CGFloat = 8
    private static let headerSpacing: CGFloat = 8

    var body: some View {
        // Scrolls only at an accessibility text size, where the contents outgrow
        // the screen.
        ScrollView {
            VStack(spacing: 0) {
                header
                MapStylePicker(settings: settings, locationManager: locationManager)
                HikingRoutesPicker(settings: settings)
                MapModesOfflineMapsRow(countries: offlineCountries, onOpen: onOpenOfflineMaps)
                MapModeCredits(settings: settings)
                    .padding(.horizontal, Self.horizontalMargin)
            }
            .padding(.top, Self.topPadding)
            .padding(.bottom, Self.bottomPadding)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                contentHeight = height
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(contentHeight)])
        // In landscape a sheet left to adapt covers the map being chosen.
        .presentationCompactAdaptation(.none)
        // In a wide window the system's own form leaves most of itself empty.
        .presentationSizing(.form.fitted(horizontal: false, vertical: true))
    }

    private var header: some View {
        // A row and not an overlay on the title, so that it is as tall as the
        // button and the ✕ stands inside the sheet's top edge. The hidden copy
        // of the button keeps the title centered, and wraps it at the largest
        // text sizes before it runs under the ✕.
        HStack(alignment: .center, spacing: Self.headerSpacing) {
            closeButton
                .hidden()
                .accessibilityHidden(true)
            Text("Map Modes")
                .font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("map-modes-title")
                .frame(maxWidth: .infinity)
            closeButton
                .accessibilityIdentifier("map-modes-close")
        }
        .padding(.horizontal, Self.horizontalMargin)
    }

    private var closeButton: some View {
        Button("Close", systemImage: "xmark", action: onClose)
            .glassButtonStyle()
            .placeCardControl()
    }
}

private struct MapModeCredits: View {
    let settings: StoredSettings

    var body: some View {
        let credits = TileAttribution.mapModes(
            selected: TileProvider.provider(id: settings.tileProviderID),
            showsHikingRoutes: settings.showsHikingRoutes,
            cards: TileProvider.all
        )
        return TileAttributionView(attribution: credits)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

#Preview("Map Modes") {
    MapModesView(
        settings: StoredSettings(defaults: .standard),
        locationManager: LocationManager(),
        offlineCountries: OfflineCountries(
            store: OfflineCountryStore(directory: FileManager.default.temporaryDirectory),
            server: nil,
            downloader: nil,
            archives: nil
        ),
        onClose: { /* a preview has nothing to close */ },
        onOpenOfflineMaps: { /* nor anywhere to go */ }
    )
}
