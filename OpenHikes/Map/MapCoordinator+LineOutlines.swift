//
//  MapCoordinator+LineOutlines.swift
//  OpenHikes
//
//  The outline of every line nobody picked one for: black over a map drawn
//  light, white over one drawn dark (``RouteStyle/defaultBorder(onDarkMap:)``).
//  Black over a dark map is all but the page's own color. A border its owner
//  did pick stays as it is, black included.
//
//  Resolved against the map's appearance, never the app's: a map kept light on
//  a dark phone draws a light page.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// An outline that stands off the map as it is drawn.
    static func mapBorderColor(on mapView: MKMapView) -> CGColor {
        #if canImport(UIKit)
        borderColor(RouteStyle.defaultBorder(onDarkMap: mapTraits(of: mapView).userInterfaceStyle == .dark))
        #else
        defaultBorderColor
        #endif
    }

    /// Outlines `renderer` in the color that stands off this map, at `alpha`, and
    /// keeps it so for as long as it is drawn.
    func outlineByTheMap(_ renderer: BorderedPolylineRenderer, on mapView: MKMapView, alpha: CGFloat = 1) {
        let color = Self.mapBorderColor(on: mapView)
        renderer.borderColor = alpha < 1 ? color.copy(alpha: alpha) : color
        mapOutlinedLines.add(renderer)
    }

    /// Draws again what holds a color resolved with ``mapTraits(of:)`` when the
    /// map turns light or dark: another map was chosen, or the phone turned over
    /// under Apple's. A renderer and a layer keep the color they were given, so
    /// whatever else is given such a color is reached from here too. The stroke
    /// under a finger is not: its next point draws it again.
    func observeMapAppearance(on mapView: MKMapView) {
        #if os(iOS)
        mapView.registerForTraitChanges(
            [UITraitUserInterfaceStyle.self]
        ) { [weak self] (map: MKMapView, _: UITraitCollection) in
            self?.restyleLineOutlines(on: map)
            self?.restyleCountryOutlines(on: map)
            self?.refreshTrailDraftTint(on: map)
        }
        #endif
    }

    /// Draws every outline the map decides again in the color it now calls for,
    /// each at the strength it had. One that already matches is left alone, so
    /// nothing is drawn again when the appearance has not changed.
    func restyleLineOutlines(on mapView: MKMapView) {
        let color = Self.mapBorderColor(on: mapView)
        for renderer in mapOutlinedLines.allObjects {
            guard let border = renderer.borderColor,
                  let restyled = color.copy(alpha: border.alpha),
                  restyled != border
            else { continue }
            renderer.borderColor = restyled
            renderer.setNeedsDisplay()
        }
        libraryMap.renderer?.setBorderColor(color)
        // The selected hike's line, unless its owner picked a border.
        guard drawnStyle.border == nil, let selected = routeRenderer,
              selected.borderColor != color
        else { return }
        selected.borderColor = color
        selected.setNeedsDisplay()
    }
}
