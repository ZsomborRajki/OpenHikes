//
//  MapTrailDraftShading.swift
//  OpenHikes
//
//  The trail being drawn, colored by difficulty or steepness:
//  ``TrailDraftShading`` has the colors, and *Color By*
//  (``RouteShading/coloring``) says which are drawn.
//
//  One overlay over the whole line, because a colored stretch does not stop
//  where a leg does. Its own stroke is clear, so where a stretch has no color
//  the leg beneath shows through, dashed or solid. It stays above the legs
//  (``addTrailDraftLegLine(_:to:)``).
//
//  Taken off while a point is held or a leg is still being routed, because
//  the line under it is moving.
//

import MapKit
import OpenHikesData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// What the map has drawn of the trail's colors.
struct TrailDraftShadeLayer {
    /// The overlay the stretches are drawn by, while there are any to draw.
    var line: MKPolyline?
    /// What ``line`` was drawn from, so that a pass that changes none of it
    /// leaves the overlay alone.
    var drawn: Drawn?
    /// Read again when a drag starts or ends, which no observation reports.
    weak var controller: TrailDraftController?
    weak var coloring: RouteShading?

    struct Drawn: Equatable {
        let revision: Int
        let coloring: RouteColoring
    }
}

extension MapView.Coordinator {
    /// Observes the trail's colors and which of them is wanted, and redraws the
    /// overlay.
    func observeTrailDraftShading(
        _ controller: TrailDraftController,
        coloring: RouteShading,
        on mapView: MKMapView
    ) {
        trailDraftShades.controller = controller
        trailDraftShades.coloring = coloring
        trackTrailDraftShading(controller, on: mapView)
    }

    private func trackTrailDraftShading(_ controller: TrailDraftController, on mapView: MKMapView) {
        refreshTrailDraftShades(on: mapView)
        reobserving(self, mapView, controller) {
            _ = controller.isEditing
            _ = controller.shading.revision
            _ = controller.draft.travelMode
            // The legs, for whether one is being routed.
            _ = controller.draft.legs
            _ = self.trailDraftShades.coloring?.coloring
        } onChange: { coordinator, map, model in
            coordinator.trackTrailDraftShading(model, on: map)
        }
    }

    /// Brings the overlay up to the colors, touching it only when what it would
    /// draw has changed.
    func refreshTrailDraftShades(on mapView: MKMapView) {
        let drawn = trailDraftShadesWanted()
        guard drawn != trailDraftShades.drawn else { return }
        trailDraftShades.drawn = drawn
        if let line = trailDraftShades.line {
            mapView.removeOverlay(line)
            trailDraftShades.line = nil
        }
        guard let drawn, let controller = trailDraftShades.controller else { return }
        let coordinates = controller.shading.stretches(for: drawn.coloring).flatMap(\.coordinates)
        guard coordinates.count > 1 else { return }
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        trailDraftShades.line = line
        mapView.addOverlay(line, level: .aboveLabels)
    }

    /// What the overlay should be drawn from, or `nil` for no overlay.
    private func trailDraftShadesWanted() -> TrailDraftShadeLayer.Drawn? {
        guard let controller = trailDraftShades.controller,
              let coloring = trailDraftShades.coloring?.coloring,
              controller.isEditing,
              controller.draft.travelMode == .hiking,
              !controller.draft.isRouting,
              trailDraftDrag == nil,
              !controller.shading.stretches(for: coloring).isEmpty
        else { return nil }
        return TrailDraftShadeLayer.Drawn(revision: controller.shading.revision, coloring: coloring)
    }

    /// One leg's line, onto the map under the trail's colors when they are up,
    /// so that a leg that changes never covers them.
    func addTrailDraftLegLine(_ line: MKPolyline, to mapView: MKMapView) {
        if let shaded = trailDraftShades.line {
            mapView.insertOverlay(line, below: shaded)
        } else {
            mapView.addOverlay(line, level: .aboveLabels)
        }
    }

    /// The overlay's renderer, or `nil` when this polyline is not it.
    func trailDraftShadeRenderer(for polyline: MKPolyline) -> DirectionalPolylineRenderer? {
        guard polyline === trailDraftShades.line,
              let drawn = trailDraftShades.drawn,
              let controller = trailDraftShades.controller else { return nil }
        let renderer = DirectionalPolylineRenderer(polyline: polyline)
        renderer.pattern = .solid
        renderer.lineWidth = Self.trailDraftLineWidth
        renderer.lineJoin = .round
        renderer.lineCap = .round
        // Clear, so that only the stretches are drawn.
        renderer.strokeColor = .clear
        renderer.setShades(
            controller.shading.stretches(for: drawn.coloring).map { stretch in
                DirectionalPolylineRenderer.Shade(
                    polyline: MKPolyline(coordinates: stretch.coordinates, count: stretch.coordinates.count),
                    color: Self.trailDraftShadeColor(stretch.shade)
                )
            }
        )
        return renderer
    }

    #if canImport(UIKit)
    private static func trailDraftShadeColor(_ shade: RouteShade) -> CGColor { UIColor(shade.color).cgColor }
    #else
    private static func trailDraftShadeColor(_ shade: RouteShade) -> CGColor { NSColor(shade.color).cgColor }
    #endif
}
