//
//  MapCoordinator+TileLayer.swift
//  OpenHikes
//
//  The hiking-route layer's place on the map: one ``HikingRoutesOverlay`` on
//  top of the base tiles and beneath every line the app draws.
//
//  At `.aboveLabels`, the level the tiles and every line share, because a level
//  is a canvas: see `MapCommunityRoutes.swift`. Within it the order is by
//  index. Every line asks ``groundOverlay`` for the floor it goes above, so a
//  layer switched on with a route already drawn slides in under it.
//

import MapKit

extension MapView.Coordinator {
    /// What every line on the map is inserted above: the layer when one is drawn,
    /// otherwise the base map's tiles, or `nil` over Apple's map with no layer.
    var groundOverlay: (any MKOverlay)? {
        if let layerOverlay { return layerOverlay }
        return tileOverlay
    }

    /// The renderer for a base map's tiles or for the layer, or `nil` for any other
    /// overlay.
    func groundRenderer(for overlay: any MKOverlay) -> MKOverlayRenderer? {
        if let tiles = overlay as? TileOverlay {
            return CachingTileOverlayRenderer(overlay: tiles)
        }
        if let hikingRoutes = overlay as? HikingRoutesOverlay {
            return HikingRoutesRenderer(overlay: hikingRoutes)
        }
        return nil
    }

    /// Installs `layer` over the map, drawn from `squares`, or removes it. A launch
    /// with no squares draws none, but still credits it, so the credit line does not
    /// depend on where the squares came from.
    ///
    /// - Returns: Whether anything changed, so the caller re-credits the map only
    ///   when it did.
    @discardableResult func applyTileLayer(
        _ layer: TileLayer?,
        squares: HikingRouteSquares?,
        on mapView: MKMapView
    ) -> Bool {
        // The empty string for "no layer", so a map built with the switch off
        // remembers its first pass, and every pass after it is free.
        let key = layer?.id ?? ""
        guard tileLayerKey != key else { return false }
        tileLayerKey = key

        if let existing = layerOverlay {
            mapView.removeOverlay(existing)
            layerOverlay = nil
        }
        guard layer != nil, let squares else { return true }

        let overlay = HikingRoutesOverlay(squares: squares)
        if let tileOverlay {
            mapView.insertOverlay(overlay, above: tileOverlay)
        } else {
            mapView.insertOverlay(overlay, at: 0, level: .aboveLabels)
        }
        layerOverlay = overlay
        return true
    }
}
