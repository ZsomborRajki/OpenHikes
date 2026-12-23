//
//  MapCoordinator+TrackingButton.swift
//  OpenHikes
//
//  The "my location" button and the map-modes button over it, in one pill:
//  what it is made of, where the row of controls it stands in sits, and when
//  that row gets out of the way.
//
//  The row rides the sheet as far as the middle detent and fades out over the
//  rest of the way up. Where that detent rests is measured, because it is 43%
//  of the way down an iPhone 17 Pro and 48% down an iPhone 14 Pro Max, a
//  spread wider than the room the button needs. The pill is a UIKit subview so
//  that a drag reaches its constraint with no SwiftUI pass between: see
//  `MapPhotoControls.swift`.
//

import Foundation
import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// Everything about the map that the row's place is measured from, apart
    /// from the sheet.
    struct RowGeometry: Equatable {
        let height: CGFloat
        /// What the row stops under when the sheet is carried up past it.
        let topInset: CGFloat
        /// What the row rests on beside a side panel, where there is no sheet.
        let bottomInset: CGFloat
        let panelInset: CGFloat
        /// Room for the credit MapKit draws on its own maps.
        let systemCredit: CGFloat

        #if os(iOS)
        /// The column the pill stands in beyond the safe area, where the system
        /// keeps one.
        var trailingColumn: TrailingBarColumn?
        #endif
    }

    /// Where the sheet's top is assumed to be until it says otherwise: the
    /// compact detent, with room for its shadow and grabber.
    private static let sheetFallbackOffset: CGFloat = 92
    private static let trackingButtonSpacing: CGFloat = 16
    /// Used only before the pill has been laid out.
    private static let trackingButtonFallbackHeight = MapView.trackingPillHeight
    /// How tall the credit MapKit draws on its own maps stands, logo and
    /// **Legal** link: measured, since MapKit says nothing of it.
    private static let systemCreditHeight: CGFloat = 21

    /// Repositions the row as the sheet moves.
    func observeSheetMetrics(_ metrics: SheetMetrics, on mapView: MKMapView) {
        sheetMetrics = metrics
        applySheetTop(on: mapView)
        // The sheet's measured rest is the bottom of the middle a place being
        // added stands in.
        placePlacementSheetDidMove(on: mapView)
        reobserving(self, mapView, metrics) {
            _ = metrics.topY
        } onChange: { coordinator, map, model in
            coordinator.observeSheetMetrics(model, on: map)
        }
    }

    /// Reapplies the row's place only when the map's own geometry has changed.
    ///
    /// Asked from two places, because the geometry comes from two: UIKit has the
    /// size and the safe area, through ``MapLayoutObserver``, and SwiftUI the
    /// panel's inset, through `MapView.update(_:_:)`. Either can land first in a
    /// rotation. The pill's column is settled first, because the row's height
    /// depends on it.
    func applySheetTopIfGeometryChanged(on mapView: MKMapView) {
        var geometry = RowGeometry(
            height: mapView.bounds.height,
            topInset: mapView.safeAreaInsets.top,
            bottomInset: mapView.safeAreaInsets.bottom,
            panelInset: sidePanelInset,
            systemCredit: systemCreditClearance
        )
        #if os(iOS)
        geometry.trailingColumn = TrailingBarColumn.current(in: mapView, extent: MapGlassPill.controlSize)
        #endif
        guard geometry != lastAppliedGeometry else { return }
        lastAppliedGeometry = geometry
        #if os(iOS)
        trackingPillPlacement?.stand(in: geometry.trailingColumn)
        #endif
        applySheetTop(on: mapView)
    }

    /// Positions the row just above the sheet's top edge, and fades it out once
    /// the sheet is past the middle detent.
    ///
    /// The constant is the controls' bottom in the map's coordinates, and `limit`
    /// a floor on it. The pill and the credit line take the same constant, and
    /// the leading pills are constrained to the credit line.
    func applySheetTop(on mapView: MKMapView) {
        guard mapView.bounds.height > 0 else { return }
        let wanted = sheetTop(in: mapView) - Self.trackingButtonSpacing
        let limit = trackingButtonLimit(in: mapView)
        let controls = max(wanted, limit)
        trackingBottomConstraint?.constant = controls
        attributionBottomConstraint?.constant = controls
        applyControlAlpha(
            encroachment: limit - wanted,
            over: fadeDistance(from: limit, in: mapView)
        )
    }

    /// Where the sheet starts, in the map's coordinates, which
    /// ``SheetMetrics``'s global Y already is: the map ignores the safe area. A
    /// report off the map is a reading in some other space, or none yet, and the
    /// compact detent is the better guess.
    ///
    /// Beside a panel there is no sheet and the reading is zero, which the
    /// fallback would take for a sheet not heard from yet. The panel's inset is
    /// what tells the two apart.
    private func sheetTop(in mapView: MKMapView) -> CGFloat {
        let height = mapView.bounds.height
        guard sidePanelInset == 0 else {
            return height - mapView.safeAreaInsets.bottom - systemCreditClearance
        }
        let reported = sheetMetrics?.topY ?? 0
        guard reported > 0, reported <= height else { return height - Self.sheetFallbackOffset }
        return reported
    }

    /// The room the row leaves under itself, beside a panel, for the credit
    /// MapKit draws on its own maps. A sheet covers that credit and a panel does
    /// not, and it stands in the corner the record button does. Nothing over
    /// tiles, whose credit is the app's own line.
    private var systemCreditClearance: CGFloat {
        #if os(iOS)
        tileOverlay == nil ? Self.systemCreditHeight + MapView.creditLineSpacing : 0
        #else
        0
        #endif
    }

    /// The highest the row may sit, as the Y of its bottom edge: where it is with
    /// the sheet at its middle detent, or under the top safe area until the sheet
    /// has been seen resting there.
    private func trackingButtonLimit(in mapView: MKMapView) -> CGFloat {
        let clearOfStatusBar = clearOfStatusBar(in: mapView)
        guard let middleRestY = sheetMetrics?.middleRestY, middleRestY > 0 else { return clearOfStatusBar }
        return max(clearOfStatusBar, middleRestY - Self.trackingButtonSpacing)
    }

    /// Clear of the status bar and the Dynamic Island, or of the top of the
    /// column the pill stands in where that is lower: a closed iPhone Duo stands
    /// its status bar there and leaves the map no top inset.
    private func clearOfStatusBar(in mapView: MKMapView) -> CGFloat {
        max(mapView.safeAreaInsets.top, trailingColumnTop)
            + trackingButtonHeight
            + Self.trackingButtonSpacing
    }

    private var trailingColumnTop: CGFloat {
        #if os(iOS)
        trackingPillPlacement?.column?.topInset ?? 0
        #else
        0
        #endif
    }

    /// How far the sheet travels while the row fades: the climb the row gives up
    /// by stopping at the middle detent, and never less than its own height, so
    /// there is a fade before that detent has been measured.
    private func fadeDistance(from limit: CGFloat, in mapView: MKMapView) -> CGFloat {
        max(limit - clearOfStatusBar(in: mapView), trackingButtonHeight)
    }

    var trackingButtonHeight: CGFloat {
        #if canImport(UIKit)
        guard let trackingButton else { return Self.trackingButtonFallbackHeight }
        let measured = max(
            trackingButton.bounds.height,
            trackingButton.intrinsicContentSize.height
        )
        return measured > 0 ? measured : Self.trackingButtonFallbackHeight
        #else
        Self.trackingButtonFallbackHeight
        #endif
    }

    /// Fades the row as the sheet comes past it by `encroachment`. No animation:
    /// the reports arrive at display rate through a drag, and one would lag the
    /// hand. The credit line fades too, because the sheet is over it by then.
    private func applyControlAlpha(encroachment: CGFloat, over fadeDistance: CGFloat) {
        #if canImport(UIKit)
        let alpha = Self.trackingButtonAlpha(
            encroachment: encroachment,
            over: fadeDistance
        )
        sheetAlpha = alpha
        // A control that is not up is left out: its own fade has it at zero, or
        // on the way there.
        var controls: [(view: UIView?, isUp: Bool)] = [(trackingButton, true), (attributionView, true)]
        #if os(iOS)
        controls += [
            (flattenButton, isFlattenButtonShown),
            (photoControls, photoCaptureController?.isAvailable == true),
            (trailDraftControls, trailDraftController?.isAvailable == true),
            (activityCapsule.host, activityCapsule.isUp),
            (junctionButton.glass, junctionButton.guide?.isOffered == true),
            (traceMap.glass, trailDraftController?.isEditing == true),
        ]
        #endif
        for control in controls where control.isUp && control.view?.alpha != alpha {
            control.view?.alpha = alpha
        }
        applyTipCardAlpha(alpha)
        #endif
    }

    /// Points the weather badge at the hiker when the map turns to follow them,
    /// at the position MapKit draws its dot at.
    ///
    /// In the first seconds of a launch MapKit has no position yet, and the badge
    /// is owed one: ``settleWeatherFocus(hikerAt:)`` pays it at the first, unless
    /// a pan has ended the follow.
    func focusWeather(following mode: MKUserTrackingMode, hikerAt coordinate: CLLocationCoordinate2D?) {
        owesWeatherTheHiker = mode != .none && coordinate == nil
        guard mode != .none, let coordinate else { return }
        weatherFocus?.focusOnHiker(at: coordinate)
    }

    /// The hiker's position reached a map that turned to follow them before it
    /// had one.
    func settleWeatherFocus(hikerAt coordinate: CLLocationCoordinate2D?) {
        guard owesWeatherTheHiker, let coordinate else { return }
        owesWeatherTheHiker = false
        weatherFocus?.focusOnHiker(at: coordinate)
    }

    /// Full opacity until the sheet reaches the row, then linearly to nothing.
    static func trackingButtonAlpha(
        encroachment: CGFloat,
        over fadeDistance: CGFloat
    ) -> CGFloat {
        guard encroachment > 0 else { return 1 }
        guard fadeDistance > 0 else { return 0 }
        return max(0, 1 - encroachment / fadeDistance)
    }

    #if canImport(UIKit)
    /// Colors the arrow for what tracking is doing: the label color at rest, the
    /// accent while the map follows the hiker. The surface under it carries the
    /// contrast, and turns over with the glyph.
    func applyTrackingTint(for mode: MKUserTrackingMode) {
        guard let trackingGlyph else { return }
        let tint: UIColor = mode == .none ? .label : Self.accentAsset
        guard trackingGlyph.tintColor != tint else { return }
        trackingGlyph.tintColor = tint
    }

    /// The one place a press of MapKit's button can be heard, since it is not a
    /// control, and where a pan that drops out of `.follow` is reported too.
    func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
        applyTrackingTint(for: mode)
        focusWeather(following: mode, hikerAt: mapView.userLocation.location?.coordinate)
    }

    /// Keeps the capsule showing the button that can do something. Observed,
    /// because access can be granted in Settings while nobody is tapping: see
    /// ``LocationManager/resume()``.
    func observeLocationAccess(_ locationManager: LocationManager, on mapView: MKMapView) {
        applyLocationAccess(denied: locationManager.isAccessDenied)
        reobserving(self, mapView, locationManager) {
            _ = locationManager.isAccessDenied
        } onChange: { coordinator, map, model in
            coordinator.observeLocationAccess(model, on: map)
        }
    }

    /// Shows exactly one of the two buttons in the capsule.
    private func applyLocationAccess(denied: Bool) {
        trackingGlyph?.isHidden = denied
        refusedTrackingButton?.isHidden = !denied
    }
    #endif
}

#if os(iOS)
extension MapView {
    /// The refused glyph's size, matched to the camera pill's.
    private static let refusedSymbolPointSize: CGFloat = 17

    /// How tall the pill stands: one control for each of its two buttons.
    static let trackingPillHeight = MapGlassPill.controlSize * 2

    /// The pill on the trailing edge: the map-modes button over the "my location"
    /// button, in one glass capsule.
    ///
    /// `MKUserTrackingButton` has no chrome of its own and draws its glyph
    /// straight onto the map, where the accent came to 1.5:1 in dark mode. So the
    /// glass carries the contrast, and the glyph's color is free to say whether
    /// tracking is on.
    func makeTrackingPill(
        for mapView: MKMapView,
        _ coordinator: Coordinator
    ) -> UIVisualEffectView {
        let tracking = MKUserTrackingButton(mapView: mapView)
        tracking.translatesAutoresizingMaskIntoConstraints = false
        // Nothing today, but a background would show as a square in the capsule.
        tracking.backgroundColor = .clear

        // The lower half: MapKit's button, or the one that stands in for it.
        let location = UIView()
        location.addSubview(tracking)
        let refused = makeRefusedTrackingButton(coordinator)
        location.addSubview(refused)

        let stack = UIStackView(arrangedSubviews: [makeMapModesButton(), location])
        stack.axis = .vertical
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false

        let glass = MapGlass.view(.capsule)
        glass.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            glass.widthAnchor.constraint(equalToConstant: MapGlassPill.controlSize),
            glass.heightAnchor.constraint(equalToConstant: Self.trackingPillHeight),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            tracking.centerXAnchor.constraint(equalTo: location.centerXAnchor),
            tracking.centerYAnchor.constraint(equalTo: location.centerYAnchor),
            refused.leadingAnchor.constraint(equalTo: location.leadingAnchor),
            refused.trailingAnchor.constraint(equalTo: location.trailingAnchor),
            refused.topAnchor.constraint(equalTo: location.topAnchor),
            refused.bottomAnchor.constraint(equalTo: location.bottomAnchor),
        ])

        coordinator.trackingGlyph = tracking
        coordinator.refusedTrackingButton = refused
        coordinator.applyTrackingTint(for: mapView.userTrackingMode)
        return glass
    }

    /// The upper half of the pill: what opens *Map Modes*, through
    /// ``MapControlModals``.
    private func makeMapModesButton() -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = MapGlassPill.symbol("map.fill")
        configuration.baseForegroundColor = .label

        let button = UIButton(
            configuration: configuration,
            // The presentation itself, which holds nothing of the map's, so
            // this closes no loop.
            primaryAction: UIAction { [mapModes] _ in mapModes.present() }
        )
        button.accessibilityLabel = String(localized: "Map Modes")
        button.accessibilityIdentifier = "map-modes-button"
        return button
    }

    /// The button that stands in the capsule when the hiker has refused location.
    /// A second button, because MapKit's cannot be told to do anything else: its
    /// tap goes to the map view, which spins an indicator and gives up.
    private func makeRefusedTrackingButton(_ coordinator: Coordinator) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(
            systemName: "location.slash",
            withConfiguration: UIImage.SymbolConfiguration(
                pointSize: Self.refusedSymbolPointSize,
                weight: .medium
            )
        )
        configuration.baseForegroundColor = .secondaryLabel

        let button = UIButton(
            configuration: configuration,
            // The map view retains the coordinator, and the button is under the
            // map view, so this has to be weak.
            primaryAction: UIAction { [weak coordinator] _ in
                coordinator?.locationAccessPrompt?.show()
            }
        )
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        button.accessibilityLabel = String(localized: "Location access off")
        button.accessibilityHint = String(localized: "Explains why OpenHikes can’t show your location.")
        button.accessibilityIdentifier = "location-access-refused"
        return button
    }
}
#endif
