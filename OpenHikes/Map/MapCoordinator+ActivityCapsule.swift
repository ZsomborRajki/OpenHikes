//
//  MapCoordinator+ActivityCapsule.swift
//  OpenHikes
//
//  Where the activity capsule (``MapActivityCapsule``) stands on the map, and
//  when: at the foot of the leading column, directly above the credit line, by
//  the owner's decision. Whichever pill shares the column stands on it while it
//  is up. It grows no further than the tracking pill across the map, and its
//  status gives way first.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
struct ActivityCapsuleParts {
    weak var host: MapActivityCapsuleControlsView?
    var clearance: CreditLineClearance?
    var isUp = false
}

extension MapView {
    private static let activityCapsuleTrailingGap: CGFloat = 8

    /// Puts the capsule at the foot of the leading column, withdrawn until its
    /// first pass. Built before the pills, whose constraints name it.
    func addActivityCapsule(
        _ activityCapsule: MapActivityCapsule,
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        alignedTo guide: UILayoutGuide,
        beside trackingPill: UIView
    ) {
        let host = MapActivityCapsuleControlsView(capsule: activityCapsule)
        coordinator.activityCapsule.clearance = placeInCreditLineSlot(
            host,
            on: mapView,
            coordinator,
            alignedTo: guide
        )
        coordinator.activityCapsule.host = host
        NSLayoutConstraint.activate([
            host.trailingAnchor.constraint(
                lessThanOrEqualTo: trackingPill.leadingAnchor,
                constant: -Self.activityCapsuleTrailingGap
            ),
        ])
        coordinator.applyCreditLineClearance()
    }
}

extension MapView.Coordinator {
    /// Observes what the capsule stands for and fades it in or out, then
    /// re-registers.
    func observeActivityCapsule(_ capsule: MapActivityCapsule) {
        activityCapsule.host?.apply(capsule.controls)
        applyActivityCapsuleVisibility(capsule, animated: activityCapsule.host?.window != nil)
        reobserving(self, capsule) {
            _ = capsule.controls
        } onChange: { coordinator, model in
            coordinator.observeActivityCapsule(model)
        }
    }

    private func applyActivityCapsuleVisibility(_ capsule: MapActivityCapsule, animated: Bool) {
        guard let host = activityCapsule.host else { return }
        let visible = capsule.activity != nil
        // Out of VoiceOver's and the tests' way at once, not once the fade is
        // over: its Stop and the bar's carry one name.
        host.accessibilityElementsHidden = !visible
        if visible != activityCapsule.isUp {
            activityCapsule.isUp = visible
            // The pills step up onto it, or back down onto the line.
            applyCreditLineClearance()
            applyJunctionButtonPlacement()
            if animated, let superview = host.superview {
                UIView.animate(withDuration: UIView.mapControlFadeDuration) {
                    superview.layoutIfNeeded()
                }
            }
        }
        host.fadeMapControl(
            visible: visible,
            restingAlpha: sheetAlpha,
            animated: animated
        ) { [weak capsule] in
            capsule?.activity == nil
        }
    }
}
#endif
