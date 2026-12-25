//
//  MapCoordinator+JunctionButton.swift
//  OpenHikes
//
//  The junction warnings button, on the map's leading edge while a walk is
//  under way, paused included: what turns ``JunctionGuide`` on and off. On the
//  map and not in Settings, by the owner's decision.
//
//  The glyph is in the accent while on, and that is an accessibility trait too,
//  because a tint is nothing VoiceOver can see.
//

import MapKit
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
struct JunctionButtonParts {
    weak var glass: UIView?
    weak var button: UIButton?
    weak var guide: JunctionGuide?
}

extension MapView.Coordinator {
    func observeJunctionGuide(_ guide: JunctionGuide) {
        junctionButton.guide = guide
        applyJunctionButton(animated: false)
        trackJunctionGuide(guide)
    }

    private func trackJunctionGuide(_ guide: JunctionGuide) {
        reobserving(self, guide) {
            _ = guide.isOffered
            _ = guide.isOn
        } onChange: { coordinator, guide in
            coordinator.applyJunctionButton(animated: true)
            coordinator.trackJunctionGuide(guide)
        }
    }

    private func applyJunctionButton(animated: Bool) {
        guard let glass = junctionButton.glass, let button = junctionButton.button else { return }
        let isOn = junctionButton.guide?.isOn == true
        button.configuration?.baseForegroundColor = isOn ? Self.accentAsset : .label
        button.accessibilityTraits = isOn ? [.button, .selected] : .button
        applyLeadingColumn()
        glass.fadeMapControl(
            visible: junctionButton.guide?.isOffered == true,
            restingAlpha: sheetAlpha,
            animated: animated
        )
    }
}

extension MapView {
    /// A fork: the one SF Symbol that draws a way dividing in two.
    static let junctionButtonSymbol = "arrow.triangle.branch"

    /// The button, withdrawn until its first pass says a walk is under way.
    func addJunctionButton(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide
    ) {
        let parts = MapGlassPill.button(
            symbol: Self.junctionButtonSymbol,
            label: String(localized: "Junction Warnings"),
            identifier: "map-junction-warnings-button"
        ) { [weak coordinator] in
            coordinator?.junctionButton.guide?.toggle()
        }
        parts.button.configuration?.baseForegroundColor = .label
        parts.button.accessibilityHint = String(
            localized: "Says which way to go before each junction while you follow a trail."
        )
        coordinator.junctionButton.glass = parts.glass
        coordinator.junctionButton.button = parts.button
        addToLeadingColumn(parts.glass, on: mapView, alignedTo: guide)
    }
}
#endif
