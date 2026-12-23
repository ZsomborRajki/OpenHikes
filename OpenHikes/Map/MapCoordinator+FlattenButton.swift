//
//  MapCoordinator+FlattenButton.swift
//  OpenHikes
//
//  The 2D button: what lays a tilted map flat again, as the one in Maps does.
//
//  A capsule of the app's own, because MapKit offers no such control for a
//  UIKit map on iOS: `MKPitchControl` and `showsPitchControl` are macOS and
//  Catalyst only, and SwiftUI's `MapPitchToggle` drives a SwiftUI `Map`. It
//  stands on the tracking pill and rides the sheet with it.
//
//  There only while the map is tilted past ``SystemMapStyle/terrainPitch``, so
//  exactly while the relief is up. Shown as the camera moves and not where it
//  settles. A tap withdraws it at once, which is what `isFlattening` is for.
//

import MapKit
#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
extension MapView.Coordinator {
    static func offersFlatten(atPitch pitch: CLLocationDegrees) -> Bool {
        pitch >= SystemMapStyle.terrainPitch
    }

    /// Every frame the camera moves, a tilt included.
    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        applyFlattenButtonVisibility(on: mapView, animated: true)
    }

    /// Where the camera came to rest, which ends a flattening.
    func flattenButtonRegionDidSettle(on mapView: MKMapView) {
        isFlattening = false
        applyFlattenButtonVisibility(on: mapView, animated: true)
    }

    /// Shows the button while the map is tilted, unless a tap has started laying
    /// it flat. A comparison until the answer changes, because this runs on every
    /// frame of a pan.
    func applyFlattenButtonVisibility(on mapView: MKMapView, animated: Bool) {
        guard let flattenButton else { return }
        let visible = !isFlattening && Self.offersFlatten(atPitch: mapView.camera.pitch)
        guard visible != isFlattenButtonShown else { return }
        isFlattenButtonShown = visible
        flattenButton.fadeMapControl(
            visible: visible,
            restingAlpha: sheetAlpha,
            animated: animated
        ) { [weak self] in
            self?.isFlattenButtonShown == false
        }
    }

    /// Lays the map flat where it is. The compass is what turns it north.
    func flatten(_ mapView: MKMapView) {
        let camera = mapView.camera
        isFlattening = true
        applyFlattenButtonVisibility(on: mapView, animated: true)
        mapView.setCamera(
            MKMapCamera(
                lookingAtCenter: camera.centerCoordinate,
                fromDistance: camera.centerCoordinateDistance,
                pitch: 0,
                heading: camera.heading
            ),
            animated: true
        )
    }
}

extension MapView {
    private static let flattenButtonSpacing: CGFloat = 8
    private static let flattenTitlePointSize: CGFloat = 15

    /// The 2D button, over `tracking`, the pill. Words, as in Maps, because no
    /// symbol reads as it.
    func addFlattenButton(
        to mapView: MKMapView,
        _ coordinator: Coordinator,
        above tracking: UIView
    ) {
        var configuration = UIButton.Configuration.plain()
        configuration.title = String(localized: "2D")
        configuration.baseForegroundColor = .label
        // The plain style's padding leaves a 44-point capsule too little width
        // for the word, which then wraps a character to a line.
        configuration.contentInsets = .zero
        configuration.titleLineBreakMode = .byClipping
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: Self.flattenTitlePointSize, weight: .semibold)
            return outgoing
        }
        let button = UIButton(
            configuration: configuration,
            // Weak, so neither the map's subviews nor its delegate closes a loop.
            primaryAction: UIAction { [weak coordinator, weak mapView] _ in
                guard let coordinator, let mapView else { return }
                coordinator.flatten(mapView)
            }
        )
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityHint = String(localized: "Shows the map flat, from straight above.")
        button.accessibilityIdentifier = "map-flatten-button"

        let glass = MapGlass.view(.capsule)
        glass.contentView.addSubview(button)
        // Starts withdrawn, because a map is built lying flat.
        glass.isHidden = true
        glass.alpha = 0
        glass.isUserInteractionEnabled = false
        mapView.addSubview(glass)

        NSLayoutConstraint.activate([
            glass.widthAnchor.constraint(equalToConstant: MapGlassPill.controlSize),
            glass.heightAnchor.constraint(equalToConstant: MapGlassPill.controlSize),
            glass.trailingAnchor.constraint(equalTo: tracking.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: tracking.topAnchor, constant: -Self.flattenButtonSpacing),
            button.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            button.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])

        coordinator.flattenButton = glass
        coordinator.applyFlattenButtonVisibility(on: mapView, animated: false)
    }
}
#endif
