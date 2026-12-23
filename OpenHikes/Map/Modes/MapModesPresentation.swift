//
//  MapModesPresentation.swift
//  OpenHikes
//
//  Whether *Map Modes* is up, raised by the map and read by whichever sheet
//  ``MapControlModals`` says presents it.
//

import SwiftUI

/// A reference type, because a `@State` flag would be an input of the root
/// view that draws the map. ``WeatherDetailPresentation`` is one for the same
/// reason.
@Observable
final class MapModesPresentation {
    private(set) var isPresented = false

    /// For ``MapControlModals/binding(_:for:)``. Building it reads the flag,
    /// so the body that builds it is the flag's reader.
    var isPresentedBinding: Binding<Bool> {
        Binding(get: { self.isPresented }, set: { self.isPresented = $0 })
    }

    func present() {
        isPresented = true
    }

    func dismiss() {
        isPresented = false
    }

    /// What the *Offline Maps* row opens, handed over by the screen that holds
    /// the map sheet's path.
    @ObservationIgnored private var openOfflineMaps: (() -> Void)?
    /// Set by the row, read once the sheet is gone.
    @ObservationIgnored private(set) var opensOfflineMapsOnDismiss = false

    func onOpenOfflineMaps(_ open: @escaping () -> Void) {
        openOfflineMaps = open
    }

    /// Closes *Map Modes* and, once it is down, opens *Offline Maps*: pushed
    /// while the sheet is still going, it would land behind it.
    func dismissOpeningOfflineMaps() {
        opensOfflineMapsOnDismiss = true
        isPresented = false
    }

    /// The sheet's `onDismiss` or, with a place card up, the card's going: see
    /// ``MapControlModals/mapModesDidDismiss()``.
    func didDismiss() {
        guard opensOfflineMapsOnDismiss else { return }
        opensOfflineMapsOnDismiss = false
        openOfflineMaps?()
    }
}
