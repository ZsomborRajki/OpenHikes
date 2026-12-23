//
//  MapCoordinator+RouteShading.swift
//  OpenHikes
//
//  The selected hike's line, colored stretch by stretch: ``RouteShading`` says
//  where the stretches come from, and ``DirectionalPolylineRenderer`` how one is
//  drawn into the line.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    func observeRouteShading(_ shading: RouteShading, on mapView: MKMapView) {
        applyRouteShading(shading)
        reobserving(self, mapView, shading) {
            _ = shading.revision
        } onChange: { coordinator, map, model in
            coordinator.observeRouteShading(model, on: map)
        }
    }

    /// Keeps the stretches as polylines, built once per answer and not once per
    /// restyle, and recolors the line with them. None, while they were measured
    /// along a line the hike has replaced since.
    func applyRouteShading(_ shading: RouteShading) {
        let current = shading.describesCurrentLine
        shadedHikeID = current ? shading.hikeID : nil
        shadedStretches = (current ? shading.stretches : []).map { stretch in
            (stretch.shade, MKPolyline(coordinates: stretch.coordinates, count: stretch.coordinates.count))
        }
        applyRouteShades()
    }

    /// Hands the live line the stretches that belong to it, each in its step's color
    /// at the line's alpha, or none when they were measured along another hike.
    func applyRouteShades() {
        guard let renderer = routeRenderer as? DirectionalPolylineRenderer else { return }
        let belongs = shadedHikeID != nil && shadedHikeID == routeID
        let alpha = Self.alpha(of: routeTint)
        let shades = belongs
            ? shadedStretches.map { stretch in
                DirectionalPolylineRenderer.Shade(
                    polyline: stretch.polyline,
                    color: Self.platformColor(stretch.shade.color)
                        .withAlphaComponent(alpha)
                        .cgColor
                )
            }
            : []
        renderer.setShades(shades)
        renderer.setNeedsDisplay()
    }

    private static func alpha(of color: Color) -> CGFloat {
        platformColor(color).cgColor.alpha
    }

    #if canImport(UIKit)
    private static func platformColor(_ color: Color) -> UIColor { UIColor(color) }
    #else
    private static func platformColor(_ color: Color) -> NSColor { NSColor(color) }
    #endif
}
