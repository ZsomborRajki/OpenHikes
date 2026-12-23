//
//  MapCoordinator+LineOutlines.swift
//  OpenHikes
//
//  The outline of every line nobody picked one for: black over a map drawn
//  light, white over one drawn dark (``RouteStyle/defaultBorder(onDarkMap:)``).
//  Black over a dark map is all but the page's own color. A border its owner
//  did pick stays as it is, black included.
//
//  Resolved against the map's appearance, never the app's: a dark phone over
//  the OpenHikes map still draws a light page. The map turns over under lines
//  already drawn, when another map is chosen or the phone turns under Apple's,
//  and a renderer holds the color it was given. So one observer of that change
//  reaches every such line and draws it again.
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

    /// Keeps the outlines following the map's appearance for as long as the map
    /// lives.
    func observeLineOutlines(on mapView: MKMapView) {
        #if os(iOS)
        mapView.registerForTraitChanges(
            [UITraitUserInterfaceStyle.self]
        ) { [weak self] (map: MKMapView, _: UITraitCollection) in
            self?.restyleLineOutlines(on: map)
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
        guard routeBorder == nil, let selected = routeRenderer as? DirectionalPolylineRenderer,
              selected.borderColor != color
        else { return }
        selected.borderColor = color
        selected.setNeedsDisplay()
    }
}
