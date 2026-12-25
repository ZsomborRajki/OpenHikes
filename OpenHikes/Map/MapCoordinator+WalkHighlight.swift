//
//  MapCoordinator+WalkHighlight.swift
//  OpenHikes
//
//  The stretches a finished walk covered, drawn over the route it was walked
//  along when the Walk Summary asks for them.
//

import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension MapView.Coordinator {
    /// Wider than the route, so a covered stretch reads as sitting on the line.
    private static let walkLineWidthFactor: CGFloat = 1.6
    /// Wider still, for the casing that keeps a tinted line over a tinted line from
    /// being one line.
    private static let walkCasingWidthFactor: CGFloat = 2.6
    private static let walkCasingAlpha: CGFloat = 0.9

    func observeWalkHighlight(_ highlight: WalkHighlight, on mapView: MKMapView) {
        applyWalkHighlight(highlight.segments, on: mapView)
        reobserving(self, mapView, highlight) {
            _ = highlight.revision
        } onChange: { coordinator, map, model in
            coordinator.observeWalkHighlight(model, on: map)
        }
    }

    /// Replaces whatever stretches are drawn with `segments`.
    func applyWalkHighlight(_ segments: [[CLLocationCoordinate2D]], on mapView: MKMapView) {
        if !walkHighlightOverlays.isEmpty || !walkHighlightCasingOverlays.isEmpty {
            mapView.removeOverlays(walkHighlightCasingOverlays + walkHighlightOverlays)
            walkHighlightCasingOverlays = []
            walkHighlightOverlays = []
        }
        guard !segments.isEmpty else { return }
        let casings = segments.map { stretch in MKPolyline(coordinates: stretch, count: stretch.count) }
        let lines = segments.map { stretch in MKPolyline(coordinates: stretch, count: stretch.count) }
        walkHighlightCasingOverlays = casings
        walkHighlightOverlays = lines
        // Casings first, then lines, both at the top of the level the route is
        // drawn at, over it.
        mapView.addOverlays(casings, level: .aboveLabels)
        mapView.addOverlays(lines, level: .aboveLabels)
        // Asked for, because adding them does not always get them drawn: on a
        // map nobody is moving, two in three stayed off it until the next pan.
        // Taking them off needs no asking.
        for overlay in casings + lines {
            mapView.renderer(for: overlay)?.setNeedsDisplay()
        }
    }

    /// The renderer for one of the walk's overlays, or `nil` for a polyline that is
    /// not one.
    func walkHighlightRenderer(for polyline: MKPolyline) -> MKPolylineRenderer? {
        if walkHighlightCasingOverlays.contains(where: { $0 === polyline }) {
            let renderer = MKPolylineRenderer(polyline: polyline)
            #if os(macOS)
            renderer.strokeColor = NSColor.white.withAlphaComponent(Self.walkCasingAlpha)
            #else
            renderer.strokeColor = UIColor.white.withAlphaComponent(Self.walkCasingAlpha)
            #endif
            renderer.lineWidth = CGFloat(drawnStyle.width) * Self.walkCasingWidthFactor
            renderer.lineJoin = .round
            renderer.lineCap = .round
            return renderer
        }
        if walkHighlightOverlays.contains(where: { $0 === polyline }) {
            let renderer = MKPolylineRenderer(polyline: polyline)
            // At full strength whatever alpha the hiker gave the line.
            #if os(macOS)
            renderer.strokeColor = NSColor(drawnStyle.tint).withAlphaComponent(1)
            #else
            renderer.strokeColor = UIColor(drawnStyle.tint).withAlphaComponent(1)
            #endif
            renderer.lineWidth = CGFloat(drawnStyle.width) * Self.walkLineWidthFactor
            renderer.lineJoin = .round
            renderer.lineCap = .round
            return renderer
        }
        return nil
    }
}
