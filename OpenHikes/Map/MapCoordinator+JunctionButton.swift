//
//  MapCoordinator+JunctionButton.swift
//  OpenHikes
//
//  The junction warnings button, on the map's leading edge while a walk is
//  under way, paused included: what turns ``JunctionGuide`` on and off. On the
//  map and not in Settings, by the owner's decision.
//
//  It stands on whatever is in the slot above the credit line, or on the line
//  itself. The glyph is in the accent while on, and that is an accessibility
//  trait too, because a tint is nothing VoiceOver can see.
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
    /// What the button can stand on, one constraint each.
    var onPhotoControls: NSLayoutConstraint?
    var onTrailDraftControls: NSLayoutConstraint?
    /// The maker's draw button, which has the slot while the maker's screen is up.
    var onTraceButton: NSLayoutConstraint?
    var onCreditLine: CreditLineClearance?
}

extension MapView.Coordinator {
    func observeJunctionGuide(_ guide: JunctionGuide) {
        junctionButton.guide = guide
        applyJunctionButton(animated: false)
        trackJunctionGuide(guide)
    }

    /// Applied once a change, animated. Applied again unanimated as the observation
    /// is renewed, the button stops fading and vanishes.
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
        applyJunctionButtonPlacement()
        glass.fadeMapControl(
            visible: junctionButton.guide?.isOffered == true,
            restingAlpha: sheetAlpha,
            animated: animated
        ) { [weak self] in
            self?.junctionButton.guide?.isOffered != true
        }
    }

    /// Stands the button on the pill in the slot above the credit line, whichever
    /// is up, or on the line when neither is. Asked whenever a pill is offered or
    /// withdrawn and whenever the line is hidden or shown.
    func applyJunctionButtonPlacement() {
        let parts = junctionButton
        guard let onPhotoControls = parts.onPhotoControls,
              let onTrailDraftControls = parts.onTrailDraftControls,
              let onCreditLine = parts.onCreditLine
        else { return }
        let onPhoto = photoCaptureController?.isAvailable == true
        let onMaker = !onPhoto && trailDraftController?.isAvailable == true
        let onTrace = !onPhoto && !onMaker && trailDraftController?.isEditing == true
        if onPhoto != onPhotoControls.isActive { onPhotoControls.isActive = onPhoto }
        if onMaker != onTrailDraftControls.isActive { onTrailDraftControls.isActive = onMaker }
        if let onTraceButton = parts.onTraceButton, onTrace != onTraceButton.isActive {
            onTraceButton.isActive = onTrace
        }
        if onPhoto || onMaker || (onTrace && parts.onTraceButton != nil) {
            onCreditLine.deactivate()
        } else {
            onCreditLine.apply(flush: attributionView?.isHidden ?? false, onCapsule: activityCapsule.isUp)
        }
    }
}

extension MapView {
    private static let junctionButtonSpacing: CGFloat = 8
    /// A fork: the one SF Symbol that draws a way dividing in two.
    static let junctionButtonSymbol = "arrow.triangle.branch"

    /// The button, withdrawn until its first pass says a walk is under way. Built
    /// after what it can stand on, because its constraints name it.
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
        coordinator.junctionButton.onCreditLine = placeInCreditLineSlot(
            parts.glass,
            on: mapView,
            coordinator,
            alignedTo: guide
        )
        if let photoControls = coordinator.photoControls {
            coordinator.junctionButton.onPhotoControls = parts.glass.bottomAnchor.constraint(
                equalTo: photoControls.topAnchor,
                constant: -Self.junctionButtonSpacing
            )
        }
        if let trailDraftControls = coordinator.trailDraftControls {
            coordinator.junctionButton.onTrailDraftControls = parts.glass.bottomAnchor.constraint(
                equalTo: trailDraftControls.topAnchor,
                constant: -Self.junctionButtonSpacing
            )
        }
        coordinator.junctionButton.onTraceButton = junctionButtonConstraint(parts.glass, onTraceButtonOf: coordinator)
        coordinator.applyJunctionButtonPlacement()
    }
}
#endif
