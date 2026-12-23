//
//  LocationAccessPrompt.swift
//  OpenHikes
//
//  What the app says when the hiker has turned location off, written once for
//  its two surfaces: the map's location button, which needs When In Use, and
//  the background-tracking switch in Settings, which needs Always. A hiker can
//  have granted one and refused the other.
//

import Foundation
import SwiftUI

/// Which location grant is missing.
enum LocationAccessNeed {
    /// For the widget and the Live Activity keeping up while the app is closed.
    case always
    /// For everything the foreground feed serves.
    case whileUsing

    var title: String {
        switch self {
        case .always: String(localized: "Background Location Off")
        case .whileUsing: String(localized: "Location Access Off")
        }
    }

    /// Names what the grant buys, and not the taps through the Settings app,
    /// which are Apple's to change.
    var message: String {
        switch self {
        case .always:
            String(localized: """
            Background Trail Tracking needs Always location access to keep your \
            widget and Live Activity updating while OpenHikes is closed.
            """)
        case .whileUsing:
            String(localized: """
            OpenHikes needs location access to show where you are and the weather \
            around you. Turn it on in Settings.
            """)
        }
    }
}

/// The map's way of asking for the alert above. The tap happens inside a
/// `UIView` MapKit owns, and the alert is SwiftUI's. ``MapControlModals`` says
/// what presents it.
@MainActor
@Observable
final class LocationAccessPrompt {
    var isShowing = false

    /// For ``MapControlModals/binding(_:for:)``.
    ///
    /// `Binding(get:set:)` calls its getter as it is made, so whichever body
    /// builds this reads the flag, and runs again when it changes. A modifier
    /// builds it in its own body. Built along with the sheet's contents, it
    /// would run the root view's body again in landscape, where
    /// ``MapSidePanel`` takes them as a view built there.
    var isShowingBinding: Binding<Bool> {
        Binding(get: { self.isShowing }, set: { self.isShowing = $0 })
    }

    func show() {
        isShowing = true
    }
}

extension View {
    /// Presents the map's refusal from `presenter`: see ``MapControlModals``.
    func locationAccessAlert(
        _ modals: MapControlModals,
        from presenter: MapControlModals.Presenter
    ) -> some View {
        modifier(MapLocationAccessAlert(modals: modals, presenter: presenter))
    }

    /// Presents ``LocationAccessNeed``'s wording, with the one button that can
    /// do anything about it.
    func locationAccessAlert(
        _ need: LocationAccessNeed,
        isPresented: Binding<Bool>
    ) -> some View {
        alert(need.title, isPresented: isPresented) {
            OpenSettingsLink.link
            Button("Not Now", role: .cancel) { /* dismiss */ }
        } message: {
            Text(need.message)
        }
    }
}

/// A modifier so that its own body, and nothing above it, reads the flag.
private struct MapLocationAccessAlert: ViewModifier {
    let modals: MapControlModals
    let presenter: MapControlModals.Presenter

    func body(content: Content) -> some View {
        content.locationAccessAlert(
            .whileUsing,
            isPresented: modals.binding(modals.locationAccess.isShowingBinding, for: presenter)
        )
    }
}
